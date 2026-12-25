use rusqlite::params;

use crate::crypto::random_hex;
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

/// A collection-scoped tag. Names are AEAD-encrypted at rest.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tag {
    pub id: String,
    pub collection_id: String,
    pub name: String,
    pub colour: String,
}

impl Session {
    fn tag_aad(&self, column: &str, tag_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "tags", column, tag_id)
    }

    pub fn create_tag(&self, collection_id: &str, name: &str, colour: &str) -> Result<Tag> {
        let _ = self.unlock_collection_key(collection_id)?;
        let meta_key = self.master()?.meta_key();
        let id = random_hex(16);
        let name_blob = seal_text(&meta_key, &self.tag_aad("name", &id), name)?;
        let colour_blob = seal_text(&meta_key, &self.tag_aad("colour", &id), colour)?;
        self.conn()?
            .execute(
                "INSERT INTO tags (id, collection_id, name, colour, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
                params![id, collection_id, name_blob, colour_blob, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(format!("cannot create tag: {e}")))?;
        Ok(Tag {
            id,
            collection_id: collection_id.to_string(),
            name: name.to_string(),
            colour: colour.to_string(),
        })
    }

    pub fn list_tags(&self, collection_id: &str) -> Result<Vec<Tag>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT id, name, colour FROM tags WHERE collection_id = ?1 ORDER BY created_at")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Option<Vec<u8>>>(2)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, name_blob, colour_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &self.tag_aad("name", &id), &name_blob)?;
            let colour = match colour_blob {
                Some(blob) => open_text(&meta_key, &self.tag_aad("colour", &id), &blob)?,
                None => String::new(),
            };
            out.push(Tag {
                id,
                collection_id: collection_id.to_string(),
                name,
                colour,
            });
        }
        Ok(out)
    }

    pub fn delete_tag(&self, tag_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute("DELETE FROM tags WHERE id = ?1", params![tag_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("tag {tag_id}")));
        }
        Ok(())
    }

    /// Attaches a tag to a note (idempotent).
    pub fn add_note_tag(&self, note_id: &str, tag_id: &str) -> Result<()> {
        let conn = self.conn()?;
        let collection_id: String = conn
            .query_row("SELECT collection_id FROM notes WHERE id = ?1", params![note_id], |r| r.get(0))
            .map_err(|_| JidarError::NotFound(format!("note {note_id}")))?;
        let tag_collection: String = conn
            .query_row("SELECT collection_id FROM tags WHERE id = ?1", params![tag_id], |r| r.get(0))
            .map_err(|_| JidarError::NotFound(format!("tag {tag_id}")))?;
        if tag_collection != collection_id {
            return Err(JidarError::Storage(
                "tag belongs to another collection".into(),
            ));
        }
        conn.execute(
            "INSERT OR REPLACE INTO item_tags (tag_id, item_type, item_id, collection_id) VALUES (?1, 'note', ?2, ?3)",
            params![tag_id, note_id, collection_id],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    pub fn remove_note_tag(&self, note_id: &str, tag_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "DELETE FROM item_tags WHERE item_type = 'note' AND item_id = ?1 AND tag_id = ?2",
                params![note_id, tag_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    /// All `(note_id, tag_id)` pairs in a collection.
    pub fn list_note_tags(&self, collection_id: &str) -> Result<Vec<(String, String)>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_id, tag_id FROM item_tags WHERE item_type = 'note' AND collection_id = ?1")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }
}

impl Session {
    pub(crate) fn item_collection(&self, item_type: &str, item_id: &str) -> Result<String> {
        let sql = match item_type {
            "note" => "SELECT collection_id FROM notes WHERE id = ?1",
            "secret" => "SELECT collection_id FROM secrets WHERE id = ?1",
            "file" => "SELECT collection_id FROM files WHERE id = ?1",
            "link" => "SELECT collection_id FROM links WHERE id = ?1",
            "document" => "SELECT collection_id FROM documents WHERE id = ?1",
            _ => return Err(JidarError::NotFound(format!("{item_type} {item_id}"))),
        };
        self.conn()?
            .query_row(sql, params![item_id], |r| r.get::<_, String>(0))
            .map_err(|_| JidarError::NotFound(format!("{item_type} {item_id}")))
    }

    /// Attaches a tag to a note, secret, file or link (idempotent).
    pub fn add_item_tag(&self, item_type: &str, item_id: &str, tag_id: &str) -> Result<()> {
        let collection_id = self.item_collection(item_type, item_id)?;
        let conn = self.conn()?;
        let tag_collection: String = conn
            .query_row("SELECT collection_id FROM tags WHERE id = ?1", params![tag_id], |r| r.get(0))
            .map_err(|_| JidarError::NotFound(format!("tag {tag_id}")))?;
        if tag_collection != collection_id {
            return Err(JidarError::Storage(
                "tag belongs to another collection".into(),
            ));
        }
        conn.execute(
            "INSERT OR REPLACE INTO item_tags (tag_id, item_type, item_id, collection_id) VALUES (?1, ?2, ?3, ?4)",
            params![tag_id, item_type, item_id, collection_id],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    pub fn remove_item_tag(&self, item_type: &str, item_id: &str, tag_id: &str) -> Result<()> {
        self.conn()?
            .execute(
                "DELETE FROM item_tags WHERE item_type = ?1 AND item_id = ?2 AND tag_id = ?3",
                params![item_type, item_id, tag_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }

    /// Every `(item_type, item_id, tag_id)` triple in a collection.
    pub fn list_item_tags(&self, collection_id: &str) -> Result<Vec<(String, String, String)>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT item_type, item_id, tag_id FROM item_tags WHERE collection_id = ?1")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }
}
