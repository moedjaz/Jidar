use rusqlite::params;
use zeroize::Zeroizing;

use crate::crypto::{aead_decrypt, aead_encrypt, random_hex, random_key, KEY_LEN};
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::keys::{collection_key_aad, file_key_aad};
use crate::vault::Session;

/// A vault collection: encrypted name/icon/colour plus a wrapped 256-bit collection key.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Collection {
    pub id: String,
    pub name: String,
    pub icon: String,
    pub colour: String,
    pub sort_order: i64,
}

pub(crate) fn key_from_bytes(bytes: &[u8]) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    if bytes.len() != KEY_LEN {
        return Err(JidarError::Crypto("unexpected key length".into()));
    }
    let mut out = Zeroizing::new([0u8; KEY_LEN]);
    out.copy_from_slice(bytes);
    Ok(out)
}

impl Session {
    fn collection_aad(&self, table: &str, column: &str, collection_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), table, column, collection_id)
    }

    pub fn create_collection(
        &self,
        name: &str,
        icon: &str,
        colour: &str,
        sort_order: i64,
    ) -> Result<Collection> {
        let master = self.master()?;
        let wrap_key = master.wrap_key();
        let meta_key = master.meta_key();
        let id = random_hex(16);
        let collection_key = random_key();
        let wrapped_key = aead_encrypt(
            &wrap_key,
            &collection_key_aad(self.vault_id(), &id),
            &collection_key[..],
        )?;
        let name_blob = seal_text(&meta_key, &self.collection_aad("collections", "name", &id), name)?;
        let icon_blob = seal_text(&meta_key, &self.collection_aad("collections", "icon", &id), icon)?;
        let colour_blob = seal_text(&meta_key, &self.collection_aad("collections", "colour", &id), colour)?;
        let now = now_unix() as i64;
        let conn = self.conn()?;
        conn.execute(
            "INSERT INTO collections (id, name, icon, colour, sort_order, wrapped_key, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?7)",
            params![id, name_blob, icon_blob, colour_blob, sort_order, wrapped_key, now],
        )
        .map_err(|e| JidarError::Storage(format!("cannot create collection: {e}")))?;

        Ok(Collection {
            id,
            name: name.to_string(),
            icon: icon.to_string(),
            colour: colour.to_string(),
            sort_order,
        })
    }

    pub fn list_collections(&self) -> Result<Vec<Collection>> {
        let master = self.master()?;
        let meta_key = master.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT id, name, icon, colour, sort_order FROM collections ORDER BY sort_order, created_at")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map([], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, Vec<u8>>(1)?,
                    row.get::<_, Vec<u8>>(2)?,
                    row.get::<_, Vec<u8>>(3)?,
                    row.get::<_, i64>(4)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;

        let mut out = Vec::new();
        for row in rows {
            let (id, name_blob, icon_blob, colour_blob, sort_order) =
                row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &self.collection_aad("collections", "name", &id), &name_blob)?;
            let icon = open_text(&meta_key, &self.collection_aad("collections", "icon", &id), &icon_blob)?;
            let colour = open_text(&meta_key, &self.collection_aad("collections", "colour", &id), &colour_blob)?;
            out.push(Collection {
                id,
                name,
                icon,
                colour,
                sort_order,
            });
        }
        Ok(out)
    }

    pub fn update_collection(
        &self,
        id: &str,
        name: &str,
        icon: &str,
        colour: &str,
        sort_order: i64,
    ) -> Result<()> {
        let master = self.master()?;
        let meta_key = master.meta_key();
        let name_blob = seal_text(&meta_key, &self.collection_aad("collections", "name", id), name)?;
        let icon_blob = seal_text(&meta_key, &self.collection_aad("collections", "icon", id), icon)?;
        let colour_blob = seal_text(&meta_key, &self.collection_aad("collections", "colour", id), colour)?;
        let changed = self
            .conn()?
            .execute(
                "UPDATE collections SET name = ?2, icon = ?3, colour = ?4, sort_order = ?5, updated_at = ?6 WHERE id = ?1",
                params![id, name_blob, icon_blob, colour_blob, sort_order, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("collection {id}")));
        }
        Ok(())
    }

    pub fn rename_collection(&self, id: &str, new_name: &str) -> Result<()> {
        let existing = self
            .list_collections()?
            .into_iter()
            .find(|c| c.id == id)
            .ok_or_else(|| JidarError::NotFound(format!("collection {id}")))?;
        self.update_collection(
            id,
            new_name,
            &existing.icon,
            &existing.colour,
            existing.sort_order,
        )
    }

    pub fn delete_collection(&self, id: &str) -> Result<()> {
        let conn = self.conn()?;
        let mut blob_ids: Vec<String> = Vec::new();
        {
            let mut stmt = conn
                .prepare("SELECT id FROM files WHERE collection_id = ?1")
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let rows = stmt
                .query_map(params![id], |r| r.get::<_, String>(0))
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            for row in rows {
                blob_ids.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
            }
        }
        {
            let mut stmt = conn
                .prepare("SELECT thumbnail_blob_id FROM files WHERE collection_id = ?1 AND thumbnail_blob_id IS NOT NULL")
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let rows = stmt
                .query_map(params![id], |r| r.get::<_, String>(0))
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            for row in rows {
                blob_ids.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
            }
        }
        {
            let mut stmt = conn
                .prepare("SELECT thumbnail_blob_id FROM links WHERE collection_id = ?1 AND thumbnail_blob_id IS NOT NULL")
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let rows = stmt
                .query_map(params![id], |r| r.get::<_, String>(0))
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            for row in rows {
                blob_ids.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
            }
        }
        let changed = conn
            .execute("DELETE FROM collections WHERE id = ?1", params![id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("collection {id}")));
        }
        let _ = conn.execute("DELETE FROM favourites WHERE collection_id = ?1", params![id]);
        let _ = conn.execute("DELETE FROM item_tags WHERE collection_id = ?1", params![id]);
        for table in [
            "fts_files",
            "fts_notes",
            "fts_links",
            "fts_secrets",
            "fts_documents",
        ] {
            let _ = conn.execute(
                &format!("DELETE FROM {table} WHERE collection_id = ?1"),
                params![id],
            );
        }
        for blob_id in blob_ids {
            let _ = self.blob_store().delete(&blob_id);
        }
        Ok(())
    }

    /// Unwraps a collection key with the master wrap key.
    pub(crate) fn unlock_collection_key(&self, collection_id: &str) -> Result<Zeroizing<[u8; KEY_LEN]>> {
        let wrap_key = self.master()?.wrap_key();
        let wrapped: Vec<u8> = self
            .conn()?
            .query_row(
                "SELECT wrapped_key FROM collections WHERE id = ?1",
                params![collection_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("collection {collection_id}")))?;
        let aad = collection_key_aad(self.vault_id(), collection_id);
        let plain = aead_decrypt(&wrap_key, &aad, &wrapped)?;
        key_from_bytes(&plain)
    }

    /// Wraps a file's random key under its collection key and stores it.
    pub(crate) fn store_file_key(
        &self,
        conn: &rusqlite::Connection,
        collection_id: &str,
        file_id: &str,
        file_key: &[u8; KEY_LEN],
    ) -> Result<()> {
        let collection_key = self.unlock_collection_key(collection_id)?;
        let aad = file_key_aad(self.vault_id(), collection_id, file_id);
        let wrapped = aead_encrypt(&collection_key, &aad, file_key)?;
        conn.execute(
            "INSERT INTO file_keys (file_id, collection_id, wrapped_key) VALUES (?1, ?2, ?3)",
            params![file_id, collection_id, wrapped],
        )
        .map_err(|e| JidarError::Storage(format!("cannot store file key: {e}")))?;
        Ok(())
    }

    /// Unwraps a file key: collection key first, then the file key.
    pub(crate) fn unlock_file_key(
        &self,
        collection_id: &str,
        file_id: &str,
    ) -> Result<Zeroizing<[u8; KEY_LEN]>> {
        let collection_key = self.unlock_collection_key(collection_id)?;
        let wrapped: Vec<u8> = self
            .conn()?
            .query_row(
                "SELECT wrapped_key FROM file_keys WHERE file_id = ?1",
                params![file_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("file key {file_id}")))?;
        let aad = file_key_aad(self.vault_id(), collection_id, file_id);
        let plain = aead_decrypt(&collection_key, &aad, &wrapped)?;
        key_from_bytes(&plain)
    }
}
