use rusqlite::params;

use crate::crypto::random_hex;
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

/// An encrypted note inside a collection.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Note {
    pub id: String,
    pub collection_id: String,
    pub folder_id: Option<String>,
    pub title: String,
    pub body: String,
    pub deleted_at: Option<i64>,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Session {
    fn note_aad(&self, column: &str, note_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "notes", column, note_id)
    }

    fn note_row(&self, note_id: &str) -> Result<Note> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, folder_id, title, body, deleted_at, created_at, updated_at FROM notes WHERE id = ?1",
                params![note_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, Option<String>>(2)?,
                        r.get::<_, Vec<u8>>(3)?,
                        r.get::<_, Vec<u8>>(4)?,
                        r.get::<_, Option<i64>>(5)?,
                        r.get::<_, i64>(6)?,
                        r.get::<_, i64>(7)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("note {note_id}")))?;
        let (id, collection_id, folder_id, title_blob, body_blob, deleted_at, created_at, updated_at) = row;
        let title = open_text(&meta_key, &self.note_aad("title", &id), &title_blob)?;
        let body = open_text(&meta_key, &self.note_aad("body", &id), &body_blob)?;
        Ok(Note {
            id,
            collection_id,
            folder_id,
            title,
            body,
            deleted_at,
            created_at,
            updated_at,
        })
    }

    pub fn create_note(&self, collection_id: &str, title: &str, body: &str) -> Result<Note> {
        let _ = self.unlock_collection_key(collection_id)?;
        let meta_key = self.master()?.meta_key();
        let id = random_hex(16);
        let title_blob = seal_text(&meta_key, &self.note_aad("title", &id), title)?;
        let body_blob = seal_text(&meta_key, &self.note_aad("body", &id), body)?;
        let now = now_unix() as i64;
        let conn = self.conn()?;
        conn.execute(
            "INSERT INTO notes (id, collection_id, title, body, created_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?5)",
            params![id, collection_id, title_blob, body_blob, now],
        )
        .map_err(|e| JidarError::Storage(format!("cannot create note: {e}")))?;
        let _ = conn.execute(
            "INSERT INTO fts_notes (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![id, collection_id, format!("{title}\n{body}")],
        );
        Ok(Note {
            id,
            collection_id: collection_id.to_string(),
            folder_id: None,
            title: title.to_string(),
            body: body.to_string(),
            deleted_at: None,
            created_at: now,
            updated_at: now,
        })
    }

    pub fn get_note(&self, note_id: &str) -> Result<Note> {
        self.note_row(note_id)
    }

    pub fn update_note(&self, note_id: &str, title: &str, body: &str) -> Result<Note> {
        let meta_key = self.master()?.meta_key();
        let title_blob = seal_text(&meta_key, &self.note_aad("title", note_id), title)?;
        let body_blob = seal_text(&meta_key, &self.note_aad("body", note_id), body)?;
        let now = now_unix() as i64;
        let conn = self.conn()?;
        let changed = conn
            .execute(
                "UPDATE notes SET title = ?2, body = ?3, updated_at = ?4 WHERE id = ?1",
                params![note_id, title_blob, body_blob, now],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("note {note_id}")));
        }
        let collection_id: String = conn
            .query_row("SELECT collection_id FROM notes WHERE id = ?1", params![note_id], |r| r.get(0))
            .map_err(|_| JidarError::NotFound(format!("note {note_id}")))?;
        let _ = conn.execute("DELETE FROM fts_notes WHERE item_id = ?1", params![note_id]);
        let _ = conn.execute(
            "INSERT INTO fts_notes (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![note_id, collection_id, format!("{title}\n{body}")],
        );
        self.note_row(note_id)
    }

    pub fn list_notes(&self, collection_id: &str, include_deleted: bool) -> Result<Vec<Note>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let sql = if include_deleted {
            "SELECT id, title, body, deleted_at, created_at, updated_at FROM notes WHERE collection_id = ?1 ORDER BY updated_at DESC"
        } else {
            "SELECT id, title, body, deleted_at, created_at, updated_at FROM notes WHERE collection_id = ?1 AND deleted_at IS NULL ORDER BY updated_at DESC"
        };
        let mut stmt = conn.prepare(sql).map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Vec<u8>>(2)?,
                    r.get::<_, Option<i64>>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, title_blob, body_blob, deleted_at, created_at, updated_at) =
                row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let title = open_text(&meta_key, &self.note_aad("title", &id), &title_blob)?;
            let body = open_text(&meta_key, &self.note_aad("body", &id), &body_blob)?;
            out.push(Note {
                id,
                collection_id: collection_id.to_string(),
                folder_id: None,
                title,
                body,
                deleted_at,
                created_at,
                updated_at,
            });
        }
        Ok(out)
    }

    pub fn delete_note(&self, note_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE notes SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
                params![note_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("note {note_id}")));
        }
        Ok(())
    }

    pub fn restore_note(&self, note_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE notes SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NOT NULL",
                params![note_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("deleted note {note_id}")));
        }
        Ok(())
    }

    pub fn purge_note(&self, note_id: &str) -> Result<()> {
        let conn = self.conn()?;
        let changed = conn
            .execute("DELETE FROM notes WHERE id = ?1", params![note_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("note {note_id}")));
        }
        let _ = conn.execute("DELETE FROM fts_notes WHERE item_id = ?1", params![note_id]);
        Ok(())
    }
}
