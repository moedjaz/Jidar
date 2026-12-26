use rusqlite::params;

use crate::crypto::random_hex;
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::vault::Session;

/// A collection-scoped folder.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Folder {
    pub id: String,
    pub collection_id: String,
    pub parent_id: Option<String>,
    pub name: String,
}

impl Session {
    fn folder_aad(&self, folder_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "folders", "name", folder_id)
    }

    pub fn create_folder(
        &self,
        collection_id: &str,
        parent_id: Option<&str>,
        name: &str,
    ) -> Result<Folder> {
        let _ = self.unlock_collection_key(collection_id)?;
        if let Some(parent) = parent_id {
            let parent_collection: Option<String> = self
                .conn()?
                .query_row(
                    "SELECT collection_id FROM folders WHERE id = ?1",
                    params![parent],
                    |r| r.get(0),
                )
                .ok();
            if parent_collection.as_deref() != Some(collection_id) {
                return Err(JidarError::NotFound(format!("folder {parent}")));
            }
        }
        let meta_key = self.master()?.meta_key();
        let id = random_hex(16);
        let name_blob = seal_text(&meta_key, &self.folder_aad(&id), name)?;
        let now = now_unix() as i64;
        self.conn()?
            .execute(
                "INSERT INTO folders (id, collection_id, parent_id, name, created_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?5)",
                params![id, collection_id, parent_id, name_blob, now],
            )
            .map_err(|e| JidarError::Storage(format!("cannot create folder: {e}")))?;
        Ok(Folder {
            id,
            collection_id: collection_id.to_string(),
            parent_id: parent_id.map(str::to_string),
            name: name.to_string(),
        })
    }

    pub fn list_folders(&self, collection_id: &str) -> Result<Vec<Folder>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT id, parent_id, name FROM folders WHERE collection_id = ?1 ORDER BY name")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?, r.get::<_, Vec<u8>>(2)?))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, parent_id, name_blob) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &self.folder_aad(&id), &name_blob)?;
            out.push(Folder {
                id,
                collection_id: collection_id.to_string(),
                parent_id,
                name,
            });
        }
        Ok(out)
    }

    pub fn rename_folder(&self, folder_id: &str, new_name: &str) -> Result<()> {
        let meta_key = self.master()?.meta_key();
        let name_blob = seal_text(&meta_key, &self.folder_aad(folder_id), new_name)?;
        let changed = self
            .conn()?
            .execute(
                "UPDATE folders SET name = ?2, updated_at = ?3 WHERE id = ?1",
                params![folder_id, name_blob, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("folder {folder_id}")));
        }
        Ok(())
    }

    pub fn delete_folder(&self, folder_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute("DELETE FROM folders WHERE id = ?1", params![folder_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("folder {folder_id}")));
        }
        Ok(())
    }
}
