//! The only network code in Jidar: fetch public metadata for links the user saves.
//!
//! Plain HTTP(S) GET only — no JavaScript, no cookies, no credentials, no vault data
//! leaves the device. Strict timeouts and size caps apply to every request.

use std::io::Read;
use std::time::Duration;

use crate::error::{JidarError, Result};

pub const MAX_HTML_BYTES: usize = 512 * 1024;
pub const MAX_THUMBNAIL_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_PLAYLIST_ENTRIES: usize = 200;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const READ_TIMEOUT: Duration = Duration::from_secs(8);
const WRITE_TIMEOUT: Duration = Duration::from_secs(5);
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

fn ensure_http_url(url: &str) -> Result<()> {
    let parsed = url::Url::parse(url).map_err(|_| JidarError::Storage("invalid URL".into()))?;
    match parsed.scheme() {
        "http" | "https" => Ok(()),
        _ => Err(JidarError::Storage(
            "only http and https URLs are allowed".into(),
        )),
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(CONNECT_TIMEOUT)
        .timeout_read(READ_TIMEOUT)
        .timeout_write(WRITE_TIMEOUT)
        .redirects(4)
        .user_agent(USER_AGENT)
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
    ensure_http_url(url)?;
    let response = agent()
        .get(url)
        .call()
        .map_err(|e| JidarError::Storage(format!("network request failed: {e}")))?;
    if !(200..300).contains(&response.status()) {
        return Err(JidarError::Storage(format!(
            "unexpected HTTP status {}",
            response.status()
        )));
    }
    let content_type = response
        .header("content-type")
        .unwrap_or_default()
        .to_string();
    let bytes = read_limited(response, limit)?;
    Ok((bytes, content_type))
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
    while let Some(pos) = lower[idx..].find("<meta") {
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
    let mut idx = 0;
    while let Some(rel) = html[idx..].find("\"videoId\":\"") {
        let id_start = idx + rel + "\"videoId\":\"".len();
        let rest = &html[id_start..];
        let len = rest.find('"').unwrap_or(0).min(16);
        let video_id: String = rest[..len]
            .chars()
            .take_while(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
            .collect();
        idx = id_start + len;
        if video_id.len() != 11 || !seen.insert(video_id.clone()) {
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

/// Downloads a thumbnail image (capped in size, http/https only).
pub fn fetch_thumbnail(url: &str) -> Result<Vec<u8>> {
    let (bytes, content_type) = get_bytes(url, MAX_THUMBNAIL_BYTES)?;
    if !content_type.is_empty() && !content_type.to_ascii_lowercase().starts_with("image/") {
        return Err(JidarError::Storage("thumbnail is not an image".into()));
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
    fn rejects_non_http_urls() {
        assert!(ensure_http_url("file:///etc/passwd").is_err());
        assert!(ensure_http_url("ftp://example.com/x").is_err());
        assert!(ensure_http_url("javascript:alert(1)").is_err());
        assert!(ensure_http_url("https://example.com").is_ok());
        assert!(ensure_http_url("  not a url").is_err());
    }
}
