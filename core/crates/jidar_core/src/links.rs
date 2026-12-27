use rusqlite::params;
use serde::{Deserialize, Serialize};
use url::Url;

use crate::blob::BlobStore;
use crate::crypto::{aead_decrypt, aead_encrypt, blake3_keyed, hkdf_derive, random_hex};
use crate::db::{meta_aad, open_opt_text, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::fetch;
use crate::header::{now_unix, BLOBS_DIR};
use crate::vault::Session;

pub const LINK_KINDS: &[&str] = &[
    "youtube_video",
    "youtube_playlist",
    "youtube_channel",
    "web_page",
];
pub const STATUS_PENDING: &str = "pending";
pub const STATUS_ENRICHED: &str = "enriched";
pub const STATUS_FAILED: &str = "failed";
/// Setting key that lets the user turn online metadata fetching off.
pub const FETCH_METADATA_SETTING: &str = "fetch_link_metadata";

const TRACKING_PARAMS: &[&str] = &[
    "fbclid", "gclid", "mc_cid", "mc_eid", "igshid", "ref", "ref_src",
];

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct PlaylistEntry {
    pub title: String,
    pub url: String,
}

/// A saved link with decrypted metadata.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Link {
    pub id: String,
    pub collection_id: String,
    pub folder_id: Option<String>,
    pub kind: String,
    pub url: String,
    pub title: String,
    pub description: String,
    pub site: String,
    pub duration_secs: Option<i64>,
    pub published_at: Option<String>,
    pub playlist: Vec<PlaylistEntry>,
    pub notes: String,
    pub status: String,
    pub has_thumbnail: bool,
    pub deleted_at: Option<i64>,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct LinkMetadataBlob {
    description: String,
    site: String,
    duration_secs: Option<i64>,
    published_at: Option<String>,
    playlist: Vec<PlaylistEntry>,
    thumbnail_url: Option<String>,
}

fn youtube_host(host: &str) -> bool {
    matches!(
        host,
        "youtube.com" | "www.youtube.com" | "m.youtube.com" | "music.youtube.com" | "youtu.be"
    )
}

fn has_valid_query(url: &Url, key: &str) -> bool {
    url.query_pairs()
        .any(|(k, v)| k == key && !v.trim().is_empty())
}

/// Normalises a saved URL for storage and duplicate detection, and classifies it.
pub fn normalize_link(raw: &str) -> Result<(String, String)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(JidarError::Storage("URL is empty".into()));
    }
    let candidate = if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("https://{trimmed}")
    };
    let mut parsed =
        Url::parse(&candidate).map_err(|_| JidarError::Storage("invalid URL".into()))?;
    match parsed.scheme() {
        "http" | "https" => {}
        _ => {
            return Err(JidarError::Storage(
                "only http and https links can be saved".into(),
            ))
        }
    }
    let host = parsed
        .host_str()
        .ok_or_else(|| JidarError::Storage("invalid URL".into()))?
        .to_ascii_lowercase();
    if host.is_empty() || !host.contains('.') && host != "localhost" {
        return Err(JidarError::Storage("invalid URL".into()));
    }
    if host
        .split('.')
        .any(|label| label.is_empty() || label.starts_with('-') || label.ends_with('-'))
    {
        return Err(JidarError::Storage("invalid URL".into()));
    }
    crate::fetch::ensure_public_url(&parsed).map_err(|_| {
        JidarError::Storage("local and private network addresses cannot be saved".into())
    })?;

    if youtube_host(&host) {
        let path = parsed.path().to_string();
        let segments: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
        if host == "youtu.be" {
            if let Some(id) = segments.first() {
                if is_video_id(id) {
                    return Ok((
                        "youtube_video".into(),
                        format!("https://www.youtube.com/watch?v={id}"),
                    ));
                }
            }
        }
        if (path.starts_with("/shorts/")
            || path.starts_with("/embed/")
            || path.starts_with("/live/"))
            && segments.len() >= 2
            && is_video_id(segments[1])
        {
            return Ok((
                "youtube_video".into(),
                format!("https://www.youtube.com/watch?v={}", segments[1]),
            ));
        }
        if path == "/watch" && has_valid_query(&parsed, "v") {
            let v = parsed
                .query_pairs()
                .find(|(k, _)| k == "v")
                .map(|(_, v)| v.to_string())
                .unwrap_or_default();
            if !is_video_id(&v) {
                return Ok(("web_page".into(), parsed.to_string()));
            }
            let mut out = String::from("https://www.youtube.com/watch?");
            out.push_str(&format!("v={}", urlencode_component(&v)));
            if let Some((_, t)) = parsed.query_pairs().find(|(k, _)| k == "t" || k == "start") {
                if !t.is_empty() {
                    out.push_str(&format!("&t={}", urlencode_component(&t)));
                }
            }
            return Ok(("youtube_video".into(), out));
        }
        if path == "/playlist" && has_valid_query(&parsed, "list") {
            let list = parsed
                .query_pairs()
                .find(|(k, _)| k == "list")
                .map(|(_, v)| v.to_string())
                .unwrap_or_default();
            return Ok((
                "youtube_playlist".into(),
                format!(
                    "https://www.youtube.com/playlist?list={}",
                    urlencode_component(&list)
                ),
            ));
        }
        if path.starts_with("/@")
            || path.starts_with("/channel/")
            || path.starts_with("/c/")
            || path.starts_with("/user/")
        {
            let mut out = format!("https://www.youtube.com{}", path.trim_end_matches('/'));
            out.push('/');
            return Ok(("youtube_channel".into(), out));
        }
        parsed.set_scheme("https").ok();
        parsed.set_host(Some("www.youtube.com")).ok();
    }

    parsed.set_fragment(None);
    let pairs: Vec<(String, String)> = parsed
        .query_pairs()
        .filter(|(k, _)| {
            let k = k.to_ascii_lowercase();
            !(k.starts_with("utm_") || TRACKING_PARAMS.contains(&k.as_str()))
        })
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect();
    let path = parsed.path().trim_end_matches('/').to_string();
    let path = if path.is_empty() {
        "/".to_string()
    } else {
        path
    };
    let mut out = format!("{}://{}", parsed.scheme(), host);
    if let Some(port) = parsed.port() {
        if !(parsed.scheme() == "http" && port == 80 || parsed.scheme() == "https" && port == 443) {
            out.push_str(&format!(":{port}"));
        }
    }
    out.push_str(&path);
    if !pairs.is_empty() {
        let mut pairs = pairs;
        pairs.sort();
        out.push('?');
        let encoded: Vec<String> = pairs
            .iter()
            .map(|(k, v)| format!("{}={}", urlencode_component(k), urlencode_component(v)))
            .collect();
        out.push_str(&encoded.join("&"));
    }
    Ok(("web_page".into(), out))
}

fn is_video_id(s: &str) -> bool {
    s.len() == 11
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

fn urlencode_component(value: &str) -> String {
    url::form_urlencoded::byte_serialize(value.as_bytes()).collect()
}

impl Session {
    fn link_aad(&self, column: &str, link_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "links", column, link_id)
    }

    fn link_blob_store(&self) -> BlobStore {
        BlobStore::new(self.vault_dir().join(BLOBS_DIR))
    }

    fn link_hmac_key(&self) -> Result<zeroize::Zeroizing<[u8; crate::crypto::KEY_LEN]>> {
        Ok(hkdf_derive(
            self.master()?.as_bytes(),
            b"jidar/link-hmac/v1",
        ))
    }

    fn thumbnail_key(&self) -> Result<zeroize::Zeroizing<[u8; crate::crypto::KEY_LEN]>> {
        Ok(hkdf_derive(
            self.master()?.as_bytes(),
            b"jidar/thumbnail-key/v1",
        ))
    }

    fn url_hmac(&self, normalized: &str) -> Result<Vec<u8>> {
        let key = self.link_hmac_key()?;
        Ok(blake3_keyed(&key, normalized.as_bytes()).to_vec())
    }

    fn reindex_link(&self, link: &Link) -> Result<()> {
        let conn = self.conn()?;
        let _ = conn.execute("DELETE FROM fts_links WHERE item_id = ?1", params![link.id]);
        let playlist: Vec<String> = link.playlist.iter().map(|p| p.title.clone()).collect();
        let content = format!(
            "{}\n{}\n{}\n{}\n{}",
            link.title,
            link.site,
            link.description,
            link.notes,
            playlist.join(" ")
        );
        let _ = conn.execute(
            "INSERT INTO fts_links (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![link.id, link.collection_id, content],
        );
        Ok(())
    }

    fn link_row(&self, link_id: &str) -> Result<Link> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, folder_id, kind, url, title, metadata, notes, status, thumbnail_blob_id, deleted_at, created_at, updated_at
                 FROM links WHERE id = ?1",
                params![link_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, Option<String>>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, Vec<u8>>(4)?,
                        r.get::<_, Option<Vec<u8>>>(5)?,
                        r.get::<_, Option<Vec<u8>>>(6)?,
                        r.get::<_, Option<Vec<u8>>>(7)?,
                        r.get::<_, String>(8)?,
                        r.get::<_, Option<String>>(9)?,
                        r.get::<_, Option<i64>>(10)?,
                        r.get::<_, i64>(11)?,
                        r.get::<_, i64>(12)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("link {link_id}")))?;
        let (
            id,
            collection_id,
            folder_id,
            kind,
            url_blob,
            title_blob,
            metadata_blob,
            notes_blob,
            status,
            thumbnail_blob_id,
            deleted_at,
            created_at,
            updated_at,
        ) = row;
        let url = open_text(&meta_key, &self.link_aad("url", &id), &url_blob)?;
        let title =
            open_opt_text(&meta_key, &self.link_aad("title", &id), title_blob)?.unwrap_or_default();
        let notes =
            open_opt_text(&meta_key, &self.link_aad("notes", &id), notes_blob)?.unwrap_or_default();
        let metadata = match metadata_blob {
            Some(blob) => {
                let json = aead_decrypt(&meta_key, &self.link_aad("metadata", &id), &blob)?;
                serde_json::from_slice::<LinkMetadataBlob>(&json).unwrap_or_default()
            }
            None => LinkMetadataBlob::default(),
        };
        Ok(Link {
            id,
            collection_id,
            folder_id,
            kind,
            url,
            title,
            description: metadata.description,
            site: metadata.site,
            duration_secs: metadata.duration_secs,
            published_at: metadata.published_at,
            playlist: metadata.playlist,
            notes,
            status,
            has_thumbnail: thumbnail_blob_id.is_some(),
            deleted_at,
            created_at,
            updated_at,
        })
    }

    /// Saves a link locally. Never touches the network; it starts in `pending` status.
    pub fn add_link(
        &self,
        collection_id: &str,
        folder_id: Option<&str>,
        raw_url: &str,
        notes: &str,
    ) -> Result<Link> {
        let _ = self.unlock_collection_key(collection_id)?;
        let (kind, normalized) = normalize_link(raw_url)?;
        let hmac = self.url_hmac(&normalized)?;
        {
            let conn = self.conn()?;
            let existing: Option<String> = conn
                .query_row(
                    "SELECT id FROM links WHERE collection_id = ?1 AND url_hmac = ?2 AND deleted_at IS NULL LIMIT 1",
                    params![collection_id, hmac],
                    |r| r.get(0),
                )
                .ok();
            if existing.is_some() {
                return Err(JidarError::Duplicate(normalized));
            }
        }
        let id = random_hex(16);
        let meta_key = self.master()?.meta_key();
        let url_blob = seal_text(&meta_key, &self.link_aad("url", &id), &normalized)?;
        let title_blob = seal_text(&meta_key, &self.link_aad("title", &id), "")?;
        let notes_blob = seal_text(&meta_key, &self.link_aad("notes", &id), notes)?;
        let metadata_blob = aead_encrypt(
            &meta_key,
            &self.link_aad("metadata", &id),
            &serde_json::to_vec(&LinkMetadataBlob::default()).unwrap_or_default(),
        )?;
        let now = now_unix() as i64;
        self.conn()?
            .execute(
                "INSERT INTO links (id, collection_id, folder_id, url, title, metadata, notes, deleted_at, created_at, updated_at, kind, url_hmac, status, thumbnail_blob_id)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, NULL, ?8, ?8, ?9, ?10, ?11, NULL)",
                params![
                    id,
                    collection_id,
                    folder_id,
                    url_blob,
                    title_blob,
                    metadata_blob,
                    notes_blob,
                    now,
                    kind,
                    hmac,
                    STATUS_PENDING
                ],
            )
            .map_err(|e| JidarError::Storage(format!("cannot save link: {e}")))?;
        let link = self.link_row(&id)?;
        self.reindex_link(&link)?;
        Ok(link)
    }

    /// Updates the user-editable fields of a link (folder, title, note).
    pub fn update_link(
        &self,
        link_id: &str,
        folder_id: Option<&str>,
        title: &str,
        notes: &str,
    ) -> Result<Link> {
        let existing = self.link_row(link_id)?;
        let meta_key = self.master()?.meta_key();
        let title_blob = seal_text(&meta_key, &self.link_aad("title", link_id), title)?;
        let notes_blob = seal_text(&meta_key, &self.link_aad("notes", link_id), notes)?;
        let changed = self
            .conn()?
            .execute(
                "UPDATE links SET folder_id = ?2, title = ?3, notes = ?4, updated_at = ?5 WHERE id = ?1",
                params![link_id, folder_id, title_blob, notes_blob, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("link {link_id}")));
        }
        let link = self.link_row(link_id)?;
        self.reindex_link(&link)?;
        let _ = existing;
        Ok(link)
    }

    pub fn get_link(&self, link_id: &str) -> Result<Link> {
        self.link_row(link_id)
    }

    pub fn list_links(&self, collection_id: &str, include_deleted: bool) -> Result<Vec<Link>> {
        let ids: Vec<String> = {
            let conn = self.conn()?;
            let sql = if include_deleted {
                "SELECT id FROM links WHERE collection_id = ?1 ORDER BY updated_at DESC"
            } else {
                "SELECT id FROM links WHERE collection_id = ?1 AND deleted_at IS NULL ORDER BY updated_at DESC"
            };
            let mut stmt = conn
                .prepare(sql)
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let rows = stmt
                .query_map(params![collection_id], |r| r.get::<_, String>(0))
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
            }
            out
        };
        let mut out = Vec::with_capacity(ids.len());
        for id in ids {
            out.push(self.link_row(&id)?);
        }
        Ok(out)
    }

    /// Checks the privacy setting and returns what the network fetch should
    /// request. Reading this under the session lock and fetching outside it
    /// keeps the vault responsive and lockable while a page download is running.
    pub fn enrichment_target(&self, link_id: &str) -> Result<(String, String)> {
        if self.get_setting(FETCH_METADATA_SETTING, "true")? == "false" {
            return Err(JidarError::Storage("metadata fetching is disabled".into()));
        }
        let link = self.link_row(link_id)?;
        Ok((link.kind, link.url))
    }

    /// Stores fetched metadata (and an optional thumbnail) for a link. Touches no network.
    pub fn apply_enrichment(
        &self,
        link_id: &str,
        fetched: fetch::FetchedMetadata,
        thumbnail: Option<Vec<u8>>,
    ) -> Result<Link> {
        let link = self.link_row(link_id)?;
        let metadata = LinkMetadataBlob {
            description: fetched.description.clone(),
            site: fetched.site.clone(),
            duration_secs: fetched.duration_secs,
            published_at: fetched.published_at.clone(),
            playlist: fetched
                .playlist
                .iter()
                .map(|p| PlaylistEntry {
                    title: p.title.clone(),
                    url: p.url.clone(),
                })
                .collect(),
            thumbnail_url: fetched.thumbnail_url.clone(),
        };
        let meta_key = self.master()?.meta_key();
        let metadata_blob = aead_encrypt(
            &meta_key,
            &self.link_aad("metadata", link_id),
            &serde_json::to_vec(&metadata).map_err(|e| JidarError::Storage(e.to_string()))?,
        )?;
        let new_title = if fetched.title.trim().is_empty() {
            if link.title.trim().is_empty() {
                metadata.site.clone()
            } else {
                link.title.clone()
            }
        } else {
            fetched.title.trim().to_string()
        };
        let title_blob = seal_text(&meta_key, &self.link_aad("title", link_id), &new_title)?;

        let old_thumb: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM links WHERE id = ?1",
                params![link_id],
                |r| r.get(0),
            )
            .ok()
            .flatten();
        let mut thumb_id: Option<String> = old_thumb.clone();
        if !link.has_thumbnail {
            if let Some(image) = thumbnail {
                let id = random_hex(16);
                let thumb_key = self.thumbnail_key()?;
                if self
                    .link_blob_store()
                    .write(&thumb_key, &id, &image)
                    .is_ok()
                {
                    if let Some(old) = old_thumb.as_deref() {
                        let _ = self.link_blob_store().delete(old);
                    }
                    thumb_id = Some(id);
                }
            }
        }

        let changed = self
            .conn()?
            .execute(
                "UPDATE links SET title = ?2, metadata = ?3, status = ?4, thumbnail_blob_id = ?5, updated_at = ?6 WHERE id = ?1",
                params![
                    link_id,
                    title_blob,
                    metadata_blob,
                    STATUS_ENRICHED,
                    thumb_id,
                    now_unix() as i64
                ],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("link {link_id}")));
        }
        let updated = self.link_row(link_id)?;
        self.reindex_link(&updated)?;
        Ok(updated)
    }

    /// Convenience wrapper that fetches and stores in one call. The bridge splits
    /// the two steps so the network never runs under the session lock.
    pub fn enrich_link(&self, link_id: &str) -> Result<Link> {
        let (kind, url) = self.enrichment_target(link_id)?;
        let (fetched, thumbnail) = fetch::fetch_link_preview(&kind, &url)?;
        self.apply_enrichment(link_id, fetched, thumbnail)
    }

    /// Marks a link as failed after an enrichment attempt that returned unusable data.
    pub fn mark_link_failed(&self, link_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "UPDATE links SET status = ?2, updated_at = ?3 WHERE id = ?1",
                params![link_id, STATUS_FAILED, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    /// Decrypts the stored thumbnail image for a link.
    pub fn link_thumbnail(&self, link_id: &str) -> Result<Vec<u8>> {
        let blob_id: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM links WHERE id = ?1",
                params![link_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("link {link_id}")))?;
        let blob_id =
            blob_id.ok_or_else(|| JidarError::NotFound(format!("thumbnail for {link_id}")))?;
        let key = self.thumbnail_key()?;
        let data = self.link_blob_store().read_by_id(&key, &blob_id)?;
        Ok(data.to_vec())
    }

    pub fn delete_link(&self, link_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE links SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
                params![link_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("link {link_id}")));
        }
        Ok(())
    }

    pub fn restore_link(&self, link_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE links SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NOT NULL",
                params![link_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("deleted link {link_id}")));
        }
        Ok(())
    }

    pub fn purge_link(&self, link_id: &str) -> Result<()> {
        let thumb: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM links WHERE id = ?1",
                params![link_id],
                |r| r.get(0),
            )
            .ok()
            .flatten();
        let changed = self
            .conn()?
            .execute("DELETE FROM links WHERE id = ?1", params![link_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("link {link_id}")));
        }
        if let Some(id) = thumb {
            let _ = self.link_blob_store().delete(&id);
        }
        let _ = self
            .conn()?
            .execute("DELETE FROM fts_links WHERE item_id = ?1", params![link_id]);
        Ok(())
    }

    /// Reads a vault setting, returning `default` when unset.
    pub fn get_setting(&self, key: &str, default: &str) -> Result<String> {
        let value: Option<String> = self
            .conn()?
            .query_row(
                "SELECT value FROM settings WHERE key = ?1",
                params![key],
                |r| r.get(0),
            )
            .ok();
        Ok(value.unwrap_or_else(|| default.to_string()))
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.conn()?
            .execute(
                "INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                params![key, value],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalises_youtube_urls() {
        let (kind, url) = normalize_link("https://youtu.be/dQw4w9WgXcQ?si=abc&t=42").unwrap();
        assert_eq!(kind, "youtube_video");
        assert_eq!(url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ");

        let (kind, url) = normalize_link("youtube.com/shorts/dQw4w9WgXcQ").unwrap();
        assert_eq!(kind, "youtube_video");
        assert_eq!(url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ");

        let (kind, url) =
            normalize_link("https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123&feature=share")
                .unwrap();
        assert_eq!(kind, "youtube_video");
        assert_eq!(url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ");

        let (kind, url) =
            normalize_link("https://www.youtube.com/playlist?list=PL123&si=xyz").unwrap();
        assert_eq!(kind, "youtube_playlist");
        assert_eq!(url, "https://www.youtube.com/playlist?list=PL123");

        let (kind, url) = normalize_link("https://www.youtube.com/@JidarVault").unwrap();
        assert_eq!(kind, "youtube_channel");
        assert_eq!(url, "https://www.youtube.com/@JidarVault/");
    }

    #[test]
    fn normalises_web_pages() {
        let (kind, url) =
            normalize_link("HTTPS://Example.COM:443/docs/?utm_source=x&b=2&a=1#section").unwrap();
        assert_eq!(kind, "web_page");
        assert_eq!(url, "https://example.com/docs?a=1&b=2");

        let (_, url) = normalize_link("example.com").unwrap();
        assert_eq!(url, "https://example.com/");
    }

    #[test]
    fn rejects_unsupported_schemes() {
        assert!(normalize_link("javascript:alert(1)").is_err());
        assert!(normalize_link("file:///etc/passwd").is_err());
        assert!(normalize_link("ftp://example.com/a").is_err());
        assert!(normalize_link("   ").is_err());
        assert!(normalize_link("not a url").is_err());
    }
}
