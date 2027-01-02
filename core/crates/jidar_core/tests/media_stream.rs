use std::fs;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use jidar_core::api;
use jidar_core::crypto::random_hex;
use jidar_core::{KdfParams, Vault, CHUNK_SIZE};

const PASS: &str = "correct horse battery staple";

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-media-stream-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn unlocked_vault(name: &str) -> (PathBuf, u64) {
    let dir = temp_dir(name);
    let path = dir.join("vault");
    Vault::create(&path, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    let handle = api::unlock_vault(path.to_string_lossy().into_owned(), PASS.into()).unwrap();
    (dir, handle)
}

fn sample_collection(handle: u64) -> String {
    api::create_collection(handle, "Videos".into(), "film".into(), "#3F6B5C".into(), 0)
        .unwrap()
        .id
}

fn pseudo_random(len: usize) -> Vec<u8> {
    let mut state: u64 = 0x9e3779b97f4a7c15;
    let mut out = vec![0u8; len];
    for byte in &mut out {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        *byte = (state >> 33) as u8;
    }
    out
}

fn parse_url(url: &str) -> (u16, String) {
    let rest = url
        .strip_prefix("http://127.0.0.1:")
        .unwrap_or_else(|| panic!("unexpected loopback URL: {url}"));
    let (port, path) = rest.split_once('/').unwrap();
    (port.parse::<u16>().unwrap(), format!("/{path}"))
}

fn request(port: u16, method: &str, path: &str, extra_headers: &str) -> (String, Vec<u8>) {
    let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    stream
        .set_write_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    let req = format!(
        "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n{extra_headers}Connection: close\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).unwrap();
    let mut raw = Vec::new();
    stream.read_to_end(&mut raw).unwrap();
    let split = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .expect("response headers");
    let headers = String::from_utf8_lossy(&raw[..split]).to_string();
    let body = raw[split + 4..].to_vec();
    (headers, body)
}

fn status_line(headers: &str) -> &str {
    headers.lines().next().unwrap_or("")
}

fn header_value<'a>(headers: &'a str, name: &str) -> Option<&'a str> {
    headers.lines().skip(1).find_map(|line| {
        let (key, value) = line.split_once(':')?;
        key.trim().eq_ignore_ascii_case(name).then(|| value.trim())
    })
}

fn wait_until_closed(port: u16) {
    let deadline = Instant::now() + Duration::from_secs(3);
    while Instant::now() < deadline {
        if TcpStream::connect(("127.0.0.1", port)).is_err() {
            return;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    panic!("loopback stream on port {port} did not close");
}

#[test]
fn stream_serves_ranges_with_a_loopback_capability_token() {
    let (_dir, handle) = unlocked_vault("ranges");
    let collection = sample_collection(handle);
    let data_len = CHUNK_SIZE * 2 + 4321;
    let data = pseudo_random(data_len);
    let file = api::import_file(
        handle,
        collection,
        "clip.mp4".into(),
        "video/mp4".into(),
        data.clone(),
    )
    .unwrap();

    let stream = api::start_video_stream(handle, file.id.clone()).unwrap();
    assert_eq!(stream.mime_type, "video/mp4");
    assert_eq!(stream.size_bytes as usize, data.len());
    assert!(stream.url.starts_with("http://127.0.0.1:"));
    assert!(!stream.url.contains("0.0.0.0"));
    let (port, path) = parse_url(&stream.url);
    assert_ne!(port, 0);
    let token = path.split('/').nth(1).unwrap();
    assert_eq!(
        token.len(),
        64,
        "capability token should be 256 bits of hex"
    );

    let (headers, body) = request(port, "GET", &path, "");
    assert_eq!(status_line(&headers), "HTTP/1.1 200 OK");
    assert_eq!(header_value(&headers, "Content-Type"), Some("video/mp4"));
    assert_eq!(header_value(&headers, "Accept-Ranges"), Some("bytes"));
    assert_eq!(header_value(&headers, "Cache-Control"), Some("no-store"));
    assert_eq!(
        header_value(&headers, "Content-Length"),
        Some(data.len().to_string().as_str())
    );
    assert_eq!(body, data);

    let (headers, body) = request(port, "GET", &path, "Range: bytes=100-999\r\n");
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(
        header_value(&headers, "Content-Range"),
        Some(format!("bytes 100-999/{data_len}").as_str())
    );
    assert_eq!(body.as_slice(), &data[100..1000]);

    let start = CHUNK_SIZE - 50;
    let end = CHUNK_SIZE + 49;
    let (headers, body) = request(
        port,
        "GET",
        &path,
        &format!("Range: bytes={start}-{end}\r\n"),
    );
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(
        header_value(&headers, "Content-Range"),
        Some(format!("bytes {start}-{end}/{data_len}").as_str())
    );
    assert_eq!(body.as_slice(), &data[start..=end]);

    let open_start = data_len - 10;
    let (headers, body) = request(
        port,
        "GET",
        &path,
        &format!("Range: bytes={open_start}-\r\n"),
    );
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(body.as_slice(), &data[open_start..]);

    let (headers, body) = request(port, "GET", &path, "Range: bytes=-5\r\n");
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(body.as_slice(), &data[data_len - 5..]);

    let (headers, body) = request(port, "GET", &path, &format!("Range: bytes={data_len}-\r\n"));
    assert_eq!(status_line(&headers), "HTTP/1.1 416 Range Not Satisfiable");
    assert_eq!(
        header_value(&headers, "Content-Range"),
        Some(format!("bytes */{data_len}").as_str())
    );
    assert!(body.is_empty());

    let (headers, body) = request(port, "HEAD", &path, "");
    assert_eq!(status_line(&headers), "HTTP/1.1 200 OK");
    assert_eq!(
        header_value(&headers, "Content-Length"),
        Some(data_len.to_string().as_str())
    );
    assert!(body.is_empty());

    // A wrong token never reaches the file contents.
    let wrong = format!("/{}/stream.mp4", random_hex(32));
    let (headers, body) = request(port, "GET", &wrong, "");
    assert!(
        status_line(&headers).contains("404"),
        "unexpected status: {}",
        status_line(&headers)
    );
    assert!(body.is_empty());

    let (headers, _) = request(port, "POST", &path, "");
    assert!(status_line(&headers).contains("405"));

    // Each open gets a fresh capability token and a fresh port.
    let second = api::start_video_stream(handle, file.id.clone()).unwrap();
    assert_ne!(second.url, stream.url);
    let (second_port, second_path) = parse_url(&second.url);
    assert_ne!(second_path, path);
    let (headers, body) = request(second_port, "GET", &second_path, "Range: bytes=0-15\r\n");
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(body.as_slice(), &data[..16]);

    api::stop_video_stream(stream.id.clone()).unwrap();
    api::stop_video_stream(second.id.clone()).unwrap();
    wait_until_closed(port);
    wait_until_closed(second_port);
}

#[test]
fn locking_the_vault_closes_active_streams_and_refuses_new_ones() {
    let (_dir, handle) = unlocked_vault("lock");
    let collection = sample_collection(handle);
    let data = pseudo_random(64 * 1024);
    let file = api::import_file(
        handle,
        collection,
        "clip.mp4".into(),
        "video/mp4".into(),
        data,
    )
    .unwrap();

    let stream = api::start_video_stream(handle, file.id.clone()).unwrap();
    let (port, path) = parse_url(&stream.url);
    let (headers, body) = request(port, "GET", &path, "Range: bytes=0-31\r\n");
    assert_eq!(status_line(&headers), "HTTP/1.1 206 Partial Content");
    assert_eq!(body.len(), 32);

    api::lock_vault(handle).unwrap();
    wait_until_closed(port);
    assert!(api::start_video_stream(handle, file.id).is_err());
}

#[test]
fn deleted_and_missing_files_cannot_be_streamed() {
    let (_dir, handle) = unlocked_vault("deleted");
    let collection = sample_collection(handle);
    let file = api::import_file(
        handle,
        collection,
        "clip.mp4".into(),
        "video/mp4".into(),
        vec![1, 2, 3, 4],
    )
    .unwrap();
    api::delete_file(handle, file.id.clone()).unwrap();
    assert!(api::start_video_stream(handle, file.id).is_err());
    assert!(api::start_video_stream(handle, "missing-file".into()).is_err());
    assert!(api::start_video_stream(999_999, "missing-file".into()).is_err());
    api::lock_vault(handle).unwrap();
}

#[test]
fn accepts_a_client_that_sends_its_request_late() {
    let (_dir, handle) = unlocked_vault("late-client");
    let collection = sample_collection(handle);
    let data = pseudo_random(8192);
    let file = api::import_file(
        handle,
        collection,
        "clip.mp4".into(),
        "video/mp4".into(),
        data.clone(),
    )
    .unwrap();
    let stream = api::start_video_stream(handle, file.id).unwrap();
    let (port, path) = parse_url(&stream.url);

    let mut tcp = TcpStream::connect(("127.0.0.1", port)).unwrap();
    tcp.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    std::thread::sleep(Duration::from_millis(150));
    let req = format!("GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n");
    tcp.write_all(req.as_bytes()).unwrap();
    let mut raw = Vec::new();
    tcp.read_to_end(&mut raw).unwrap();
    let split = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .expect("response headers");
    let headers = String::from_utf8_lossy(&raw[..split]);
    assert_eq!(status_line(&headers), "HTTP/1.1 200 OK");
    assert_eq!(&raw[split + 4..], data.as_slice());

    api::stop_video_stream(stream.id).unwrap();
    wait_until_closed(port);
}
