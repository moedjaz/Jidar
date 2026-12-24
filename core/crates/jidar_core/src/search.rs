use rusqlite::params;

use crate::db::{meta_aad, open_opt_text, open_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

/// One search result across notes and files in a collection.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SearchHit {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
}

fn fts_query(raw: &str) -> String {
    raw.split_whitespace()
        .filter(|t| !t.is_empty())
        .map(|t| format!("\"{}\"", t.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" ")
}

impl Session {
    /// Basic full-text search across note titles/bodies and file names inside the
    /// encrypted database. Terms are ANDed.
    pub fn search(&self, collection_id: &str, query: &str) -> Result<Vec<SearchHit>> {
        let meta_key = self.master()?.meta_key();
        let match_expr = fts_query(query);
        if match_expr.is_empty() {
            return Ok(Vec::new());
        }
        let conn = self.conn()?;
        let mut hits = Vec::new();

        let mut note_stmt = conn
            .prepare(
                "SELECT n.id, n.title FROM fts_notes f JOIN notes n ON n.id = f.item_id
                 WHERE fts_notes MATCH ?1 AND f.collection_id = ?2 AND n.deleted_at IS NULL
                 ORDER BY n.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let note_rows = note_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in note_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "notes", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "note".into(),
                item_id: id,
                title,
            });
        }

        let mut file_stmt = conn
            .prepare(
                "SELECT t.id, t.name FROM fts_files f JOIN files t ON t.id = f.item_id
                 WHERE fts_files MATCH ?1 AND f.collection_id = ?2 AND t.deleted_at IS NULL
                 ORDER BY t.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let file_rows = file_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in file_rows {
            let (id, name_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "files", "name", &id),
                &name_blob,
            )?;
            hits.push(SearchHit {
                item_type: "file".into(),
                item_id: id,
                title,
            });
        }

        let mut secret_stmt = conn
            .prepare(
                "SELECT s.id, s.title FROM fts_secrets f JOIN secrets s ON s.id = f.item_id
                 WHERE fts_secrets MATCH ?1 AND f.collection_id = ?2 AND s.deleted_at IS NULL
                 ORDER BY s.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let secret_rows = secret_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in secret_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "secrets", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "secret".into(),
                item_id: id,
                title,
            });
        }

        let mut doc_stmt = conn
            .prepare(
                "SELECT d.id, d.title FROM fts_documents f JOIN documents d ON d.id = f.item_id
                 WHERE fts_documents MATCH ?1 AND f.collection_id = ?2 AND d.deleted_at IS NULL
                 ORDER BY d.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let doc_rows = doc_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in doc_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(
                &meta_key,
                &meta_aad(self.vault_id(), "documents", "title", &id),
                &title_blob,
            )?;
            hits.push(SearchHit {
                item_type: "document".into(),
                item_id: id,
                title,
            });
        }

        let mut link_stmt = conn
            .prepare(
                "SELECT l.id, l.title FROM fts_links f JOIN links l ON l.id = f.item_id
                 WHERE fts_links MATCH ?1 AND f.collection_id = ?2 AND l.deleted_at IS NULL
                 ORDER BY l.updated_at DESC LIMIT 50",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let link_rows = link_stmt
            .query_map(params![match_expr, collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Option<Vec<u8>>>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        for row in link_rows {
            let (id, title_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_opt_text(
                &meta_key,
                &meta_aad(self.vault_id(), "links", "title", &id),
                title_blob,
            )?
            .unwrap_or_default();
            hits.push(SearchHit {
                item_type: "link".into(),
                item_id: id,
                title,
            });
        }
        Ok(hits)
    }

    /// Marks an item as a favourite.
    pub fn add_favourite(&self, collection_id: &str, item_type: &str, item_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "INSERT OR REPLACE INTO favourites (item_type, item_id, collection_id, created_at) VALUES (?1, ?2, ?3, ?4)",
                params![item_type, item_id, collection_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    pub fn remove_favourite(&self, item_type: &str, item_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "DELETE FROM favourites WHERE item_type = ?1 AND item_id = ?2",
                params![item_type, item_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    /// Favourited items in a collection, as `(item_type, item_id)`.
    pub fn list_favourites(&self, collection_id: &str) -> Result<Vec<(String, String)>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_type, item_id FROM favourites WHERE collection_id = ?1 ORDER BY created_at DESC")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }
}
