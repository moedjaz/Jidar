//! Loopback-only HTTP range server for streaming decrypted vault files.
//!
//! Each stream binds `127.0.0.1:0`, gets a random capability token in its URL,
//! decrypts only the requested byte ranges from the vault, and stops when the
//! caller closes it or the vault locks. No plaintext is written to disk.

use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::Duration;

use zeroize::Zeroizing;

use crate::crypto::random_hex;

const MAX_REQUEST_HEADER_BYTES: usize = 16 * 1024;
const RESPONSE_CHUNK_BYTES: u64 = 256 * 1024;
const MAX_CONCURRENT_CONNECTIONS: usize = 8;
const ACCEPT_POLL_INTERVAL: Duration = Duration::from_millis(5);

pub type RangeReader = Arc<dyn Fn(u64, u64) -> Result<Zeroizing<Vec<u8>>, String> + Send + Sync>;

#[derive(Clone, Debug)]
pub struct StreamRuntime {
    pub id: String,
    pub url: String,
    pub content_type: String,
}

struct ActiveStream {
    handle: u64,
    stop: Arc<AtomicBool>,
}

fn active_streams() -> &'static Mutex<HashMap<String, ActiveStream>> {
    static STREAMS: OnceLock<Mutex<HashMap<String, ActiveStream>>> = OnceLock::new();
    STREAMS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn streams_lock() -> std::sync::MutexGuard<'static, HashMap<String, ActiveStream>> {
    active_streams().lock().unwrap_or_else(|p| p.into_inner())
}

/// Starts a loopback stream for one file and returns its capability URL.
pub fn start(
    handle: u64,
    file_name: &str,
    mime_type: &str,
    size_bytes: u64,
    reader: RangeReader,
) -> Result<StreamRuntime, String> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
        .map_err(|e| format!("cannot start video stream: {e}"))?;
    let port = listener
        .local_addr()
        .map_err(|e| format!("cannot read video stream address: {e}"))?
        .port();
    listener
        .set_nonblocking(true)
        .map_err(|e| format!("cannot configure video stream: {e}"))?;

    let id = random_hex(16);
    let token = random_hex(32);
    let extension = stream_extension(file_name, mime_type);
    let safe_name = format!("stream.{extension}");
    let expected_path = format!("/{token}/{safe_name}");
    let url = format!("http://127.0.0.1:{port}{expected_path}");
    let content_type = content_type_for(mime_type, &extension);
    let stop = Arc::new(AtomicBool::new(false));
    let connections = Arc::new(AtomicUsize::new(0));

    streams_lock().insert(
        id.clone(),
        ActiveStream {
            handle,
            stop: Arc::clone(&stop),
        },
    );

    let thread_id = id.clone();
    let thread_stop = Arc::clone(&stop);
    let thread_expected_path = expected_path.clone();
    let thread_content_type = content_type.clone();
    let spawn = thread::Builder::new()
        .name("jidar-video-stream".into())
        .spawn(move || {
            serve_loop(
                listener,
                thread_expected_path,
                thread_content_type,
                size_bytes,
                reader,
                connections,
                thread_stop,
            );
            let mut map = streams_lock();
            if let Some(entry) = map.get(&thread_id) {
                if Arc::ptr_eq(&entry.stop, &stop) {
                    map.remove(&thread_id);
                }
            }
        });
    if let Err(e) = spawn {
        streams_lock().remove(&id);
        return Err(format!("cannot start video stream: {e}"));
    }

    Ok(StreamRuntime {
        id,
        url,
        content_type,
    })
}

/// Stops one stream and closes its listener.
pub fn stop(id: &str) {
    let entry = streams_lock().remove(id);
    if let Some(entry) = entry {
        entry.stop.store(true, Ordering::SeqCst);
    }
}

/// Stops every stream belonging to a vault session (used on lock).
pub fn stop_for_handle(handle: u64) {
    let mut map = streams_lock();
    let keys: Vec<String> = map
        .iter()
        .filter(|(_, entry)| entry.handle == handle)
        .map(|(id, _)| id.clone())
        .collect();
    for key in keys {
        if let Some(entry) = map.remove(&key) {
            entry.stop.store(true, Ordering::SeqCst);
        }
    }
}

fn serve_loop(
    listener: TcpListener,
    expected_path: String,
    content_type: String,
    size_bytes: u64,
    reader: RangeReader,
    connections: Arc<AtomicUsize>,
    stop: Arc<AtomicBool>,
) {
    let expected_path = Arc::new(expected_path);
    while !stop.load(Ordering::SeqCst) {
        match listener.accept() {
            Ok((stream, addr)) => {
                if !addr.ip().is_loopback() {
                    continue;
                }
                let current = connections.fetch_add(1, Ordering::SeqCst);
                if current >= MAX_CONCURRENT_CONNECTIONS {
                    connections.fetch_sub(1, Ordering::SeqCst);
                    continue;
                }
                let path = Arc::clone(&expected_path);
                let content_type = content_type.clone();
                let reader = Arc::clone(&reader);
                let stop = Arc::clone(&stop);
                let guard = ConnectionGuard(Arc::clone(&connections));
                let spawned = thread::Builder::new()
                    .name("jidar-video-conn".into())
                    .spawn(move || {
                        let _guard = guard;
                        handle_connection(stream, &path, &content_type, size_bytes, &reader, &stop);
                    });
                if spawned.is_err() {
                    // Guard was moved into the failed closure only on success; restore the count.
                    // The spawn failure drops the closure (and its guard) automatically.
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                thread::sleep(ACCEPT_POLL_INTERVAL);
            }
            Err(_) => break,
        }
    }
}

struct ConnectionGuard(Arc<AtomicUsize>);

impl Drop for ConnectionGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

struct Request {
    method: String,
    path: String,
    range: Option<String>,
}

fn read_request(stream: &mut TcpStream) -> Option<Request> {
    let mut buffer = Vec::with_capacity(1024);
    let mut chunk = [0u8; 1024];
    loop {
        if buffer.windows(4).any(|w| w == b"\r\n\r\n") {
            break;
        }
        if buffer.len() >= MAX_REQUEST_HEADER_BYTES {
            return None;
        }
        match stream.read(&mut chunk) {
            Ok(0) => return None,
            Ok(n) => buffer.extend_from_slice(&chunk[..n]),
            Err(e)
                if e.kind() == std::io::ErrorKind::WouldBlock
                    || e.kind() == std::io::ErrorKind::Interrupted =>
            {
                thread::sleep(Duration::from_millis(2));
            }
            Err(_) => return None,
        }
    }
    let text = String::from_utf8_lossy(&buffer);
    let mut lines = text.split("\r\n");
    let request_line = lines.next()?;
    let mut parts = request_line.split_whitespace();
    let method = parts.next()?.to_string();
    let target = parts.next()?;
    if !target.starts_with('/') {
        return None;
    }
    let path = target
        .split(['?', '#'])
        .next()
        .unwrap_or(target)
        .to_string();
    let mut range = None;
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            if name.trim().eq_ignore_ascii_case("range") {
                range = Some(value.trim().to_string());
                break;
            }
        }
    }
    Some(Request {
        method,
        path,
        range,
    })
}

enum ByteRange {
    Full,
    Partial { start: u64, end: u64 },
    Unsatisfiable,
}

fn parse_range(header: Option<&str>, total: u64) -> ByteRange {
    let Some(header) = header else {
        return ByteRange::Full;
    };
    let trimmed = header.trim();
    if trimmed.is_empty() {
        return ByteRange::Full;
    }
    let Some(spec) = trimmed
        .strip_prefix("bytes=")
        .or_else(|| trimmed.strip_prefix("BYTES="))
    else {
        return ByteRange::Unsatisfiable;
    };
    if spec.contains(',') {
        return ByteRange::Unsatisfiable;
    }
    let Some((start_part, end_part)) = spec.trim().split_once('-') else {
        return ByteRange::Unsatisfiable;
    };
    if total == 0 {
        return ByteRange::Unsatisfiable;
    }
    if start_part.is_empty() {
        let Ok(suffix) = end_part.trim().parse::<u64>() else {
            return ByteRange::Unsatisfiable;
        };
        if suffix == 0 {
            return ByteRange::Unsatisfiable;
        }
        let start = total.saturating_sub(suffix);
        return ByteRange::Partial {
            start,
            end: total - 1,
        };
    }
    let Ok(start) = start_part.trim().parse::<u64>() else {
        return ByteRange::Unsatisfiable;
    };
    if start >= total {
        return ByteRange::Unsatisfiable;
    }
    let end = if end_part.trim().is_empty() {
        total - 1
    } else {
        let Ok(end) = end_part.trim().parse::<u64>() else {
            return ByteRange::Unsatisfiable;
        };
        if end < start {
            return ByteRange::Unsatisfiable;
        }
        end.min(total - 1)
    };
    ByteRange::Partial { start, end }
}

fn write_headers(
    stream: &mut TcpStream,
    status: &str,
    content_type: &str,
    content_length: u64,
    content_range: Option<&str>,
) -> std::io::Result<()> {
    let mut headers = format!(
        "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {content_length}\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n"
    );
    if let Some(range) = content_range {
        headers.push_str(&format!("Content-Range: {range}\r\n"));
    }
    headers.push_str("\r\n");
    stream.write_all(headers.as_bytes())
}

fn handle_connection(
    mut stream: TcpStream,
    expected_path: &str,
    content_type: &str,
    size_bytes: u64,
    reader: &RangeReader,
    stop: &Arc<AtomicBool>,
) {
    // Accepted sockets can inherit the listener's non-blocking mode on Windows.
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
    let _ = stream.set_nodelay(true);

    let Some(request) = read_request(&mut stream) else {
        return;
    };
    if request.path != expected_path {
        let _ = write_headers(&mut stream, "404 Not Found", "text/plain", 0, None);
        return;
    }
    if request.method != "GET" && request.method != "HEAD" {
        let _ = write_headers(&mut stream, "405 Method Not Allowed", "text/plain", 0, None);
        return;
    }

    let (start, end, partial) = match parse_range(request.range.as_deref(), size_bytes) {
        ByteRange::Full => {
            if size_bytes == 0 {
                if request.method == "HEAD" {
                    let _ = write_headers(&mut stream, "200 OK", content_type, 0, None);
                } else {
                    let _ = write_headers(&mut stream, "200 OK", content_type, 0, None);
                }
                return;
            }
            (0, size_bytes - 1, false)
        }
        ByteRange::Partial { start, end } => (start, end, true),
        ByteRange::Unsatisfiable => {
            let content_range = format!("bytes */{size_bytes}");
            let _ = write_headers(
                &mut stream,
                "416 Range Not Satisfiable",
                "text/plain",
                0,
                Some(&content_range),
            );
            return;
        }
    };

    let length = end - start + 1;
    if request.method == "HEAD" {
        let content_range = partial.then(|| format!("bytes {start}-{end}/{size_bytes}"));
        let status = if partial {
            "206 Partial Content"
        } else {
            "200 OK"
        };
        let _ = write_headers(
            &mut stream,
            status,
            content_type,
            length,
            content_range.as_deref(),
        );
        return;
    }

    // Decrypt the first slice before promising a response, so a locked or
    // corrupted vault fails closed with an error instead of a truncated 200.
    let first_len = length.min(RESPONSE_CHUNK_BYTES);
    let first = match reader(start, first_len) {
        Ok(data) if data.len() as u64 == first_len => data,
        _ => {
            let _ = write_headers(
                &mut stream,
                "500 Internal Server Error",
                "text/plain",
                0,
                None,
            );
            return;
        }
    };

    let content_range = partial.then(|| format!("bytes {start}-{end}/{size_bytes}"));
    let status = if partial {
        "206 Partial Content"
    } else {
        "200 OK"
    };
    if write_headers(
        &mut stream,
        status,
        content_type,
        length,
        content_range.as_deref(),
    )
    .is_err()
    {
        return;
    }
    if stream.write_all(&first).is_err() {
        return;
    }
    let mut offset = start + first_len;
    while offset <= end {
        if stop.load(Ordering::SeqCst) {
            return;
        }
        let remaining = end - offset + 1;
        let chunk_len = remaining.min(RESPONSE_CHUNK_BYTES);
        let data = match reader(offset, chunk_len) {
            Ok(data) if data.len() as u64 == chunk_len => data,
            _ => return,
        };
        if stream.write_all(&data).is_err() {
            return;
        }
        offset += chunk_len;
    }
}

fn stream_extension(file_name: &str, mime_type: &str) -> String {
    let from_name = file_name
        .rsplit_once('.')
        .map(|(_, ext)| ext.to_ascii_lowercase())
        .filter(|ext| {
            !ext.is_empty() && ext.len() <= 8 && ext.chars().all(|c| c.is_ascii_alphanumeric())
        });
    if let Some(ext) = from_name {
        return ext;
    }
    match mime_type.to_ascii_lowercase().as_str() {
        "video/mp4" => "mp4",
        "video/quicktime" => "mov",
        "video/x-m4v" => "m4v",
        "video/webm" => "webm",
        "video/x-matroska" => "mkv",
        "video/x-msvideo" => "avi",
        "video/x-ms-wmv" => "wmv",
        "video/mpeg" => "mpeg",
        "video/3gpp" => "3gp",
        "video/mp2t" => "ts",
        _ => "bin",
    }
    .to_string()
}

fn content_type_for(mime_type: &str, extension: &str) -> String {
    let mime = mime_type.trim();
    if mime.to_ascii_lowercase().starts_with("video/") {
        return mime.to_string();
    }
    match extension {
        "mp4" | "m4v" => "video/mp4",
        "mov" => "video/quicktime",
        "webm" => "video/webm",
        "mkv" => "video/x-matroska",
        "avi" => "video/x-msvideo",
        "wmv" => "video/x-ms-wmv",
        "mpg" | "mpeg" => "video/mpeg",
        "3gp" => "video/3gpp",
        "ts" => "video/mp2t",
        _ => "application/octet-stream",
    }
    .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_range_headers() {
        assert!(matches!(parse_range(None, 100), ByteRange::Full));
        assert!(matches!(
            parse_range(Some("bytes=0-9"), 100),
            ByteRange::Partial { start: 0, end: 9 }
        ));
        assert!(matches!(
            parse_range(Some("bytes=90-"), 100),
            ByteRange::Partial { start: 90, end: 99 }
        ));
        assert!(matches!(
            parse_range(Some("bytes=-10"), 100),
            ByteRange::Partial { start: 90, end: 99 }
        ));
        assert!(matches!(
            parse_range(Some("bytes=100-120"), 100),
            ByteRange::Unsatisfiable
        ));
        assert!(matches!(
            parse_range(Some("bytes=0-1,4-5"), 100),
            ByteRange::Unsatisfiable
        ));
        assert!(matches!(
            parse_range(Some("bytes=10-5"), 100),
            ByteRange::Unsatisfiable
        ));
    }

    #[test]
    fn derives_safe_extension_and_content_type() {
        assert_eq!(stream_extension("clip.MP4", "video/mp4"), "mp4");
        assert_eq!(stream_extension("noext", "video/webm"), "webm");
        assert_eq!(
            stream_extension("../evil name", "application/octet-stream"),
            "bin"
        );
        assert_eq!(
            content_type_for("video/quicktime", "mov"),
            "video/quicktime"
        );
        assert_eq!(content_type_for("", "mkv"), "video/x-matroska");
    }
}
