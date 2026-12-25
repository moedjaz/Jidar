//! The only network code in Jidar: fetch public metadata for links the user saves.
//!
//! Plain HTTP(S) GET only — no JavaScript, no cookies, no credentials, no vault data
//! leaves the device. Only public internet addresses are contacted: loopback,
//! private, link-local, multicast and unspecified targets are refused after name
//! resolution, and every redirect hop is re-validated. Strict wall-clock deadlines
//! and size caps apply to every request.

use std::io::Read;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, ToSocketAddrs};
use std::time::{Duration, Instant};

use url::{Host, Url};

use crate::error::{JidarError, Result};

pub const MAX_HTML_BYTES: usize = 512 * 1024;
pub const MAX_THUMBNAIL_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_PLAYLIST_ENTRIES: usize = 200;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const READ_TIMEOUT: Duration = Duration::from_secs(8);
const WRITE_TIMEOUT: Duration = Duration::from_secs(5);
/// Wall-clock budget for one metadata fetch, including every redirect hop.
const TOTAL_TIMEOUT: Duration = Duration::from_secs(20);
const MAX_REDIRECTS: usize = 4;
const USER_AGENT: &str = "Jidar/0.1 (offline-first vault; metadata fetch only)";

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FetchedPlaylistEntry {
    pub title: String,
    pub url: String,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FetchedMetadata {
    pub title: String,
    pub description: String,
    pub site: String,
    pub thumbnail_url: Option<String>,
    pub duration_secs: Option<i64>,
    pub published_at: Option<String>,
    pub playlist: Vec<FetchedPlaylistEntry>,
}

fn is_public_v4(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    !(ip.is_loopback()
        || ip.is_private()
        || ip.is_link_local()
        || ip.is_multicast()
        || ip.is_unspecified()
        || ip.is_broadcast()
        || ip.is_documentation()
        || o[0] == 0
        || (o[0] == 100 && (o[1] & 0xc0) == 64)
        || (o[0] == 192 && o[1] == 0 && o[2] == 0)
        || (o[0] == 192 && o[1] == 88 && o[2] == 99)
        || (o[0] == 198 && (o[1] == 18 || o[1] == 19))
        || o[0] >= 240)
}

fn is_public_v6(ip: Ipv6Addr) -> bool {
    if ip.is_unspecified() || ip.is_loopback() || ip.is_multicast() {
        return false;
    }
    if let Some(mapped) = ip.to_ipv4_mapped() {
        return is_public_v4(mapped);
    }
    let seg = ip.segments();
    // Deprecated IPv4-compatible ::/96 embeds an IPv4 address.
    if seg[0..6] == [0, 0, 0, 0, 0, 0] {
        return false;
    }
    // NAT64 well-known prefix 64:ff9b::/96.
    if seg[0] == 0x0064 && seg[1] == 0xff9b {
        return false;
    }
    // 6to4 2002::/16 and Teredo 2001::/32 tunnel over IPv4.
    if seg[0] == 0x2002 {
        return false;
    }
    if seg[0] == 0x2001 && seg[1] == 0x0000 {
        return false;
    }
    // Documentation 2001:db8::/32.
    if seg[0] == 0x2001 && seg[1] == 0x0db8 {
        return false;
    }
    // Unique local fc00::/7, link-local fe80::/10, site-local fec0::/10.
    if (seg[0] & 0xfe00) == 0xfc00
        || (seg[0] & 0xffc0) == 0xfe80
        || (seg[0] & 0xffc0) == 0xfec0
    {
        return false;
    }
    true
}

/// True for addresses on the public internet (never loopback, private, LAN, link-local,
/// multicast, unspecified or reserved ranges).
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_v4(v4),
        IpAddr::V6(v6) => is_public_v6(v6),
    }
}

fn blocked_host() -> JidarError {
    JidarError::Storage("local and private network addresses cannot be fetched".into())
}

/// Validates that a URL is an http(s) URL pointing at a public host. Name
/// resolution is validated separately by the resolver on every connection.
pub fn ensure_public_url(url: &Url) -> Result<()> {
    match url.scheme() {
        "http" | "https" => {}
        _ => {
            return Err(JidarError::Storage(
                "only http and https URLs are allowed".into(),
            ))
        }
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err(JidarError::Storage(
            "URLs with embedded credentials are not allowed".into(),
        ));
    }
    match url.host() {
        Some(Host::Ipv4(v4)) => {
            if is_public_v4(v4) {
                Ok(())
            } else {
                Err(blocked_host())
            }
        }
        Some(Host::Ipv6(v6)) => {
            if is_public_v6(v6) {
                Ok(())
            } else {
                Err(blocked_host())
            }
        }
        Some(Host::Domain(name)) => {
            let lower = name.trim_end_matches('.').to_ascii_lowercase();
            let blocked_suffixes = [
                ".localhost",
                ".local",
                ".internal",
                ".lan",
                ".home.arpa",
                ".onion",
            ];
            if lower.is_empty()
                || lower == "localhost"
                || blocked_suffixes.iter().any(|s| lower.ends_with(s))
            {
                Err(blocked_host())
            } else {
                Ok(())
            }
        }
        None => Err(JidarError::Storage("invalid URL".into())),
    }
}

fn ensure_http_url(url: &str) -> Result<Url> {
    let parsed = Url::parse(url).map_err(|_| JidarError::Storage("invalid URL".into()))?;
    ensure_public_url(&parsed)?;
    Ok(parsed)
}

/// Refuses to connect to any non-public address, including redirect targets and
/// hostnames that resolve to private ranges.
struct PublicResolver;

impl ureq::Resolver for PublicResolver {
    fn resolve(&self, netloc: &str) -> std::io::Result<Vec<SocketAddr>> {
        let addrs: Vec<SocketAddr> = netloc.to_socket_addrs()?.collect();
        if addrs.is_empty() {
            return Err(std::io::Error::new(
                std::io::ErrorKind::NotFound,
                "no addresses for host",
            ));
        }
        if addrs.iter().any(|a| !is_public_ip(a.ip())) {
            return Err(std::io::Error::new(
                std::io::ErrorKind::PermissionDenied,
                "host resolves to a non-public address",
            ));
        }
        Ok(addrs)
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(CONNECT_TIMEOUT)
        .timeout_read(READ_TIMEOUT)
        .timeout_write(WRITE_TIMEOUT)
        .timeout(TOTAL_TIMEOUT)
        .redirects(0)
        .user_agent(USER_AGENT)
        .resolver(|netloc: &str| {
            <PublicResolver as ureq::Resolver>::resolve(&PublicResolver, netloc)
        })
        .build()
}

fn read_limited(response: ureq::Response, limit: usize) -> Result<Vec<u8>> {
    if let Some(len) = response
        .header("content-length")
        .and_then(|v| v.trim().parse::<u64>().ok())
    {
        if len as usize > limit {
            return Err(JidarError::Storage("response too large".into()));
        }
    }
    let mut buf = Vec::new();
    response
        .into_reader()
        .take(limit as u64 + 1)
        .read_to_end(&mut buf)
        .map_err(|e| JidarError::Storage(format!("network read failed: {e}")))?;
    if buf.len() > limit {
        return Err(JidarError::Storage("response too large".into()));
    }
    Ok(buf)
}

fn get_bytes(url: &str, limit: usize) -> Result<(Vec<u8>, String)> {
    let mut current = ensure_http_url(url)?;
    let agent = agent();
    let deadline = Instant::now() + TOTAL_TIMEOUT;
    for _ in 0..=MAX_REDIRECTS {
        ensure_public_url(&current)?;
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(JidarError::Storage("network request timed out".into()));
        }
        let response = agent
            .get(current.as_str())
            .timeout(remaining)
            .call()
            .map_err(|e| JidarError::Storage(format!("network request failed: {e}")))?;
        let status = response.status();
        if matches!(status, 301 | 302 | 303 | 307 | 308) {
            let location = response
                .header("location")
                .ok_or_else(|| JidarError::Storage("redirect without a location".into()))?;
            let next = current
                .join(location.trim())
                .map_err(|_| JidarError::Storage("invalid redirect target".into()))?;
            ensure_public_url(&next)?;
            current = next;
            continue;
        }
        if !(200..300).contains(&status) {
            return Err(JidarError::Storage(format!("unexpected HTTP status {status}")));
        }
        let content_type = response
            .header("content-type")
            .unwrap_or_default()
            .to_string();
        let bytes = read_limited(response, limit)?;
        return Ok((bytes, content_type));
    }
    Err(JidarError::Storage("too many redirects".into()))
}

fn decode_entities(input: &str) -> String {
    input
        .replace("&amp;", "&")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&#x2F;", "/")
        .replace("&nbsp;", " ")
}

fn attr_value(tag: &str, name: &str) -> Option<String> {
    let lower = tag.to_ascii_lowercase();
    for quote in ['"', '\''] {
        let needle = format!("{name}={quote}");
        if let Some(start) = lower.find(&needle) {
            let value_start = start + needle.len();
            if let Some(end_rel) = tag[value_start..].find(quote) {
                return Some(decode_entities(&tag[value_start..value_start + end_rel]));
            }
        }
    }
    None
}

/// Extracts `<meta property/name=... content=...>` values from HTML.
pub(crate) fn extract_meta(html: &str, keys: &[&str]) -> Option<String> {
    let lower = html.to_ascii_lowercase();
    let mut idx = 0;
    while idx < lower.len() {
        let pos = lower[idx..].find("<meta")?;
        let start = idx + pos;
        let end = match lower[start..].find('>') {
            Some(e) => start + e,
            None => break,
        };
        let tag = &html[start..end];
        let key = attr_value(tag, "property")
            .or_else(|| attr_value(tag, "name"))
            .unwrap_or_default();
        if keys.iter().any(|k| key.eq_ignore_ascii_case(k)) {
            if let Some(content) = attr_value(tag, "content") {
                if !content.trim().is_empty() {
                    return Some(content.trim().to_string());
                }
            }
        }
        idx = end + 1;
    }
    None
}

pub(crate) fn extract_title_tag(html: &str) -> Option<String> {
    let lower = html.to_ascii_lowercase();
    let start = lower.find("<title")?;
    let open_end = lower[start..].find('>')? + start;
    let close = lower[open_end..].find("</title>")? + open_end;
    if open_end + 1 > close || close > html.len() {
        return None;
    }
    let text = html[open_end + 1..close].trim();
    if text.is_empty() {
        None
    } else {
        Some(decode_entities(text))
    }
}

pub(crate) fn extract_playlist(html: &str) -> Vec<FetchedPlaylistEntry> {
    let mut out: Vec<FetchedPlaylistEntry> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let needle = "\"videoId\":\"";
    let mut idx = 0;
    while idx < html.len() {
        let Some(rel) = html[idx..].find(needle) else {
            break;
        };
        let id_start = idx + rel + needle.len();
        let rest = &html[id_start..];
        let mut end = 0usize;
        for (i, c) in rest.char_indices() {
            if i >= 16 || !(c.is_ascii_alphanumeric() || c == '-' || c == '_') {
                break;
            }
            end = i + c.len_utf8();
        }
        let video_id = &rest[..end];
        let advance = if end > 0 {
            end
        } else {
            rest.chars().next().map(|c| c.len_utf8()).unwrap_or(1)
        };
        idx = id_start + advance;
        if video_id.len() != 11 || !seen.insert(video_id.to_string()) {
            continue;
        }
        out.push(FetchedPlaylistEntry {
            title: String::new(),
            url: format!("https://www.youtube.com/watch?v={video_id}"),
        });
        if out.len() >= MAX_PLAYLIST_ENTRIES {
            break;
        }
    }
    out
}

/// oEmbed metadata for a YouTube video (no HTML parsing needed).
pub fn fetch_youtube_video(url: &str) -> Result<FetchedMetadata> {
    let encoded: String = url::form_urlencoded::byte_serialize(url.as_bytes()).collect();
    let oembed = format!("https://www.youtube.com/oembed?format=json&url={encoded}");
    let (bytes, _) = get_bytes(&oembed, MAX_HTML_BYTES)?;
    let json: serde_json::Value = serde_json::from_slice(&bytes)
        .map_err(|_| JidarError::Storage("invalid oEmbed response".into()))?;
    let title = json
        .get("title")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    let site = json
        .get("author_name")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    let thumbnail_url = json
        .get("thumbnail_url")
        .and_then(|v| v.as_str())
        .map(str::to_string);
    Ok(FetchedMetadata {
        title,
        description: String::new(),
        site,
        thumbnail_url,
        duration_secs: None,
        published_at: None,
        playlist: Vec::new(),
    })
}

/// Generic page metadata from Open Graph tags and the `<title>` element.
pub fn fetch_page_metadata(url: &str) -> Result<FetchedMetadata> {
    let (bytes, _) = get_bytes(url, MAX_HTML_BYTES)?;
    let html = String::from_utf8_lossy(&bytes).to_string();
    Ok(parse_page_metadata(&html, url))
}

/// Fetches page metadata for a link and, best-effort, its thumbnail image.
/// No vault state is touched here, so callers can run it outside any session lock.
pub fn fetch_link_preview(kind: &str, url: &str) -> Result<(FetchedMetadata, Option<Vec<u8>>)> {
    let fetched = match kind {
        "youtube_video" => fetch_youtube_video(url)?,
        _ => fetch_page_metadata(url)?,
    };
    if fetched.title.trim().is_empty() && fetched.description.trim().is_empty() {
        return Err(JidarError::Storage("no metadata found on page".into()));
    }
    let thumbnail = fetched
        .thumbnail_url
        .as_deref()
        .and_then(|thumb_url| fetch_thumbnail(thumb_url).ok());
    Ok((fetched, thumbnail))
}

pub(crate) fn parse_page_metadata(html: &str, url: &str) -> FetchedMetadata {
    let title = extract_meta(html, &["og:title", "twitter:title"])
        .or_else(|| extract_title_tag(html))
        .unwrap_or_default();
    let description = extract_meta(
        html,
        &["og:description", "twitter:description", "description"],
    )
    .unwrap_or_default();
    let site = extract_meta(html, &["og:site_name"]).unwrap_or_else(|| {
        url::Url::parse(url)
            .ok()
            .and_then(|u| u.host_str().map(str::to_string))
            .unwrap_or_default()
    });
    let thumbnail_url = extract_meta(html, &["og:image", "twitter:image"]);
    let published_at = extract_meta(html, &["article:published_time", "og:updated_time"]);
    let duration_secs = extract_meta(html, &["og:video:duration", "video:duration"])
        .and_then(|v| v.parse::<i64>().ok());
    let playlist = extract_playlist(html);
    FetchedMetadata {
        title,
        description,
        site,
        thumbnail_url,
        duration_secs,
        published_at,
        playlist,
    }
}

fn looks_like_image(bytes: &[u8]) -> bool {
    bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a])
        || bytes.starts_with(&[0xff, 0xd8, 0xff])
        || bytes.starts_with(b"GIF87a")
        || bytes.starts_with(b"GIF89a")
        || (bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP")
}

/// Downloads a thumbnail image (capped in size, http/https only, public hosts only,
/// and only when the response really is an image).
pub fn fetch_thumbnail(url: &str) -> Result<Vec<u8>> {
    let (bytes, content_type) = get_bytes(url, MAX_THUMBNAIL_BYTES)?;
    let declared_image = !content_type.is_empty()
        && content_type
            .to_ascii_lowercase()
            .starts_with("image/");
    if !bytes.is_empty() && !looks_like_image(&bytes) {
        return Err(JidarError::Storage("thumbnail is not an image".into()));
    }
    if !content_type.is_empty() && !declared_image {
        return Err(JidarError::Storage("thumbnail is not an image".into()));
    }
    if bytes.is_empty() {
        return Err(JidarError::Storage("thumbnail is empty".into()));
    }
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_open_graph_and_title() {
        let html = r#"<html><head>
            <title>Fallback &amp; Title</title>
            <meta property="og:title" content="Real &quot;Title&quot;" />
            <meta property="og:description" content="A description" />
            <meta property="og:site_name" content="Example Site" />
            <meta property="og:image" content="https://example.com/img.png" />
            <meta property="article:published_time" content="2024-05-01T10:00:00Z" />
            <meta property="og:video:duration" content="212" />
        </head></html>"#;
        let meta = parse_page_metadata(html, "https://example.com/watch");
        assert_eq!(meta.title, "Real \"Title\"");
        assert_eq!(meta.description, "A description");
        assert_eq!(meta.site, "Example Site");
        assert_eq!(
            meta.thumbnail_url.as_deref(),
            Some("https://example.com/img.png")
        );
        assert_eq!(meta.published_at.as_deref(), Some("2024-05-01T10:00:00Z"));
        assert_eq!(meta.duration_secs, Some(212));
    }

    #[test]
    fn falls_back_to_title_and_host() {
        let html = "<html><head><title>  Plain Page  </title></head></html>";
        let meta = parse_page_metadata(html, "https://www.example.org/a/b");
        assert_eq!(meta.title, "Plain Page");
        assert_eq!(meta.site, "www.example.org");
        assert!(meta.thumbnail_url.is_none());
    }

    #[test]
    fn extracts_playlist_video_ids() {
        let html = r#"..."videoId":"dQw4w9WgXcQ","title":... "videoId":"abcDEF12345" ... "videoId":"dQw4w9WgXcQ""#;
        let entries = extract_playlist(html);
        assert_eq!(entries.len(), 2);
        assert_eq!(
            entries[0].url,
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
        );
        assert_eq!(
            entries[1].url,
            "https://www.youtube.com/watch?v=abcDEF12345"
        );
    }

    #[test]
    fn multibyte_playlist_does_not_panic() {
        let html = "\"videoId\":\"aéééééééééééé\"";
        assert!(extract_playlist(html).is_empty());
        let html2 = "\"videoId\":\"éééééééééééééééééééé\"";
        assert!(extract_playlist(html2).is_empty());
        let html3 = "\"videoId\":\"dQw4w9WgXcQ\"";
        assert_eq!(extract_playlist(html3).len(), 1);
        // A truncated multi-byte sequence at the end of the input.
        let html4 = "\"videoId\":\"dQw4w9Wé";
        assert!(extract_playlist(html4).is_empty());
    }

    #[test]
    fn rejects_non_http_urls() {
        assert!(ensure_http_url("file:///etc/passwd").is_err());
        assert!(ensure_http_url("ftp://example.com/x").is_err());
        assert!(ensure_http_url("javascript:alert(1)").is_err());
        assert!(ensure_http_url("https://example.com").is_ok());
        assert!(ensure_http_url("  not a url").is_err());
    }

    #[test]
    fn rejects_local_and_private_targets() {
        for url in [
            "http://localhost/",
            "http://localhost:9090/",
            "http://127.0.0.1/",
            "http://127.0.0.1:8080/admin",
            "http://10.0.0.5/",
            "http://192.168.1.1/",
            "http://169.254.169.254/latest/meta-data/",
            "http://172.16.0.1/",
            "http://0.0.0.0/",
            "http://[::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://[fc00::1]/",
            "http://[fe80::1]/",
            "http://2130706433/",
            "http://127.1/",
            "http://device.localhost/",
            "http://printer.local/",
            "https://user:pass@example.com/",
        ] {
            assert!(ensure_http_url(url).is_err(), "{url} should be blocked");
        }
        assert!(ensure_http_url("https://example.com/").is_ok());
        assert!(ensure_http_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ").is_ok());
        assert!(ensure_http_url("https://93.184.216.34/").is_ok());
        assert!(ensure_http_url("https://[2606:2800:220:1:248:1893:25c8:1946]/").is_ok());
    }

    #[test]
    fn public_ip_classification() {
        assert!(is_public_ip("93.184.216.34".parse().unwrap()));
        assert!(!is_public_ip("127.0.0.1".parse().unwrap()));
        assert!(!is_public_ip("10.1.2.3".parse().unwrap()));
        assert!(!is_public_ip("192.168.0.1".parse().unwrap()));
        assert!(!is_public_ip("169.254.169.254".parse().unwrap()));
        assert!(!is_public_ip("100.64.0.1".parse().unwrap()));
        assert!(!is_public_ip("192.88.99.1".parse().unwrap()));
        assert!(!is_public_ip("::1".parse().unwrap()));
        assert!(!is_public_ip("fd00::1".parse().unwrap()));
        assert!(!is_public_ip("::ffff:10.0.0.1".parse().unwrap()));
        assert!(is_public_ip("2606:2800:220:1:248:1893:25c8:1946".parse().unwrap()));
        // Tunnelling and translation ranges that embed IPv4 addresses.
        assert!(!is_public_ip("::7f00:1".parse().unwrap()));
        assert!(!is_public_ip("::127.0.0.1".parse().unwrap()));
        assert!(!is_public_ip("64:ff9b::7f00:1".parse().unwrap()));
        assert!(!is_public_ip("64:ff9b::a00:1".parse().unwrap()));
        assert!(!is_public_ip("2002:7f00:1::".parse().unwrap()));
        assert!(!is_public_ip("2002:c0a8:101::1".parse().unwrap()));
        assert!(!is_public_ip("2001:0:4136:e378:8000:63bf:3fff:fdd2".parse().unwrap()));
        assert!(!is_public_ip("fec0::1".parse().unwrap()));
        assert!(!is_public_ip("2001:db8::1".parse().unwrap()));
    }

    #[test]
    fn rejects_tunnelled_ipv6_urls() {
        for url in [
            "http://[::127.0.0.1]/",
            "http://[64:ff9b::7f00:1]/",
            "http://[2002:7f00:1::]/",
            "http://[2001:0:4136:e378:8000:63bf:3fff:fdd2]/",
            "http://[fec0::1]/",
            "http://192.88.99.1/",
        ] {
            assert!(ensure_http_url(url).is_err(), "{url} should be blocked");
        }
    }

    #[test]
    fn thumbnail_urls_use_the_same_public_policy() {
        // A page's og:image pointing at a local or tunnelled address must never
        // be contacted, even though the page URL itself was public.
        for url in [
            "http://127.0.0.1/thumb.png",
            "http://[::1]/thumb.png",
            "http://[::ffff:127.0.0.1]/thumb.png",
            "http://[64:ff9b::a00:1]/thumb.png",
            "http://169.254.169.254/latest/meta-data/",
        ] {
            assert!(fetch_thumbnail(url).is_err(), "{url} should be blocked");
        }
        let meta = parse_page_metadata(
            "<meta property=\"og:image\" content=\"http://[2002:7f00:1::]/t.png\">",
            "https://example.com/",
        );
        assert_eq!(meta.thumbnail_url.as_deref(), Some("http://[2002:7f00:1::]/t.png"));
        assert!(fetch_link_preview("web_page", "https://127.0.0.1/").is_err());
    }

    #[test]
    fn thumbnail_sniffing() {
        let png = [0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0];
        let jpeg = [0xff, 0xd8, 0xff, 0xe0, 0, 0, 0, 0];
        assert!(looks_like_image(&png));
        assert!(looks_like_image(&jpeg));
        assert!(!looks_like_image(b"<html><script>alert(1)</script>"));
        assert!(!looks_like_image(b"BM"));
    }
}
