use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::crypto::{aead_decrypt, aead_encrypt, random_hex};
use crate::db::{meta_aad, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::search::{GlobalSearchHit, SearchFilters};
use crate::vault::Session;

/// A saved search: name, text query and the filters it was saved with.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SmartFolder {
    pub id: String,
    pub collection_id: String,
    pub name: String,
    pub query: String,
    pub types: Vec<String>,
    pub tag_ids: Vec<String>,
    pub days: i64,
    pub favourites_only: bool,
    pub created_at: i64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct SmartFolderQuery {
    query: String,
    types: Vec<String>,
    tag_ids: Vec<String>,
    days: i64,
    favourites_only: bool,
}

impl Session {
    fn smart_aad(&self, column: &str, id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "smart_folders", column, id)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn create_smart_folder(
        &self,
        collection_id: &str,
        name: &str,
        query: &str,
        types: &[String],
        tag_ids: &[String],
        days: i64,
        favourites_only: bool,
    ) -> Result<SmartFolder> {
        let _ = self.unlock_collection_key(collection_id)?;
        let id = random_hex(16);
        let meta_key = self.master()?.meta_key();
        let name_blob = seal_text(&meta_key, &self.smart_aad("name", &id), name)?;
        let payload = SmartFolderQuery {
            query: query.to_string(),
            types: types.to_vec(),
            tag_ids: tag_ids.to_vec(),
            days,
            favourites_only,
        };
        let payload_blob = aead_encrypt(
            &meta_key,
            &self.smart_aad("query", &id),
            &serde_json::to_vec(&payload).map_err(|e| JidarError::Storage(e.to_string()))?,
        )?;
        let now = now_unix() as i64;
        let sort_order: i64 = self
            .conn()?
            .query_row(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM smart_folders WHERE collection_id = ?1",
                params![collection_id],
                |r| r.get(0),
            )
            .unwrap_or(0);
        self.conn()?
            .execute(
                "INSERT INTO smart_folders (id, collection_id, name, query, sort_order, created_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![id, collection_id, name_blob, payload_blob, sort_order, now],
            )
            .map_err(|e| JidarError::Storage(format!("cannot save smart folder: {e}")))?;
        Ok(SmartFolder {
            id,
            collection_id: collection_id.to_string(),
            name: name.to_string(),
            query: query.to_string(),
            types: types.to_vec(),
            tag_ids: tag_ids.to_vec(),
            days,
            favourites_only,
            created_at: now,
        })
    }

    pub fn list_smart_folders(&self, collection_id: &str) -> Result<Vec<SmartFolder>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare(
                "SELECT id, name, query, created_at FROM smart_folders
                 WHERE collection_id = ?1 ORDER BY sort_order, created_at",
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Vec<u8>>(2)?,
                    r.get::<_, i64>(3)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, name_blob, query_blob, created_at) =
                row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &self.smart_aad("name", &id), &name_blob)?;
            let payload = self.open_payload(&meta_key, &id, &query_blob)?;
            out.push(SmartFolder {
                id,
                collection_id: collection_id.to_string(),
                name,
                query: payload.query,
                types: payload.types,
                tag_ids: payload.tag_ids,
                days: payload.days,
                favourites_only: payload.favourites_only,
                created_at,
            });
        }
        Ok(out)
    }

    fn open_payload(
        &self,
        meta_key: &[u8; crate::crypto::KEY_LEN],
        id: &str,
        blob: &[u8],
    ) -> Result<SmartFolderQuery> {
        let json = aead_decrypt(meta_key, &self.smart_aad("query", id), blob)?;
        Ok(serde_json::from_slice::<SmartFolderQuery>(&json).unwrap_or_default())
    }

    pub fn delete_smart_folder(&self, smart_folder_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute("DELETE FROM smart_folders WHERE id = ?1", params![smart_folder_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("smart folder {smart_folder_id}")));
        }
        Ok(())
    }

    /// Runs a saved search and returns its current hits.
    pub fn run_smart_folder(&self, smart_folder_id: &str) -> Result<Vec<GlobalSearchHit>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        let (collection_id, query_blob): (String, Vec<u8>) = conn
            .query_row(
                "SELECT collection_id, query FROM smart_folders WHERE id = ?1",
                params![smart_folder_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(|_| JidarError::NotFound(format!("smart folder {smart_folder_id}")))?;
        drop(conn);
        let payload = self.open_payload(&meta_key, smart_folder_id, &query_blob)?;
        let now = now_unix() as i64;
        let filters = SearchFilters {
            item_types: payload.types,
            collection_ids: vec![collection_id],
            tag_ids: payload.tag_ids,
            updated_after: if payload.days > 0 {
                Some(now.saturating_sub(payload.days.max(0).saturating_mul(86_400)))
            } else {
                None
            },
            updated_before: None,
            favourites_only: payload.favourites_only,
        };
        self.search_global(&payload.query, &filters)
    }
}
