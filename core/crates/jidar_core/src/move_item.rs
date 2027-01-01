use rusqlite::params;

use crate::crypto::aead_encrypt;
use crate::error::{JidarError, Result};
use crate::header::now_unix;
use crate::keys::file_key_aad;
use crate::vault::Session;

impl Session {
    /// Moves one item into another collection without duplicating it.
    ///
    /// Files have their per-file key re-wrapped under the destination collection
    /// key. Collection-scoped folders, tags and document scan links that would
    /// cross collections are detached, while favourites follow the item.
    pub fn move_item(
        &self,
        item_type: &str,
        item_id: &str,
        target_collection_id: &str,
    ) -> Result<()> {
        let source_collection = self.item_collection(item_type, item_id)?;
        if source_collection == target_collection_id {
            return Ok(());
        }
        let _ = self.unlock_collection_key(target_collection_id)?;
        let now = now_unix() as i64;

        match item_type {
            "file" => {
                let file_key = self.unlock_file_key(&source_collection, item_id)?;
                let target_key = self.unlock_collection_key(target_collection_id)?;
                let wrapped = aead_encrypt(
                    &target_key,
                    &file_key_aad(self.vault_id(), target_collection_id, item_id),
                    &file_key[..],
                )?;
                let attached_docs = self.linked_document_ids(item_id)?;
                let conn = self.conn()?;
                let tx = conn
                    .unchecked_transaction()
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "UPDATE file_keys SET collection_id = ?2, wrapped_key = ?3 WHERE file_id = ?1",
                    params![item_id, target_collection_id, wrapped],
                )
                .map_err(|e| JidarError::Storage(format!("cannot rewrap file key: {e}")))?;
                tx.execute(
                    "UPDATE files SET collection_id = ?2, folder_id = NULL, updated_at = ?3 WHERE id = ?1",
                    params![item_id, target_collection_id, now],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "DELETE FROM document_files WHERE file_id = ?1 AND collection_id <> ?2",
                    params![item_id, target_collection_id],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "UPDATE favourites SET collection_id = ?2 WHERE item_type = 'file' AND item_id = ?1",
                    params![item_id, target_collection_id],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "DELETE FROM item_tags WHERE item_type = 'file' AND item_id = ?1",
                    params![item_id],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "UPDATE fts_files SET collection_id = ?2 WHERE item_id = ?1",
                    params![item_id, target_collection_id],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.commit()
                    .map_err(|e| JidarError::Storage(format!("cannot move file: {e}")))?;
                for document_id in attached_docs {
                    if let Ok(doc_collection) = self.conn()?.query_row(
                        "SELECT collection_id FROM documents WHERE id = ?1",
                        params![document_id],
                        |r| r.get::<_, String>(0),
                    ) {
                        if doc_collection == source_collection {
                            let _ = self.reindex_document_by_id(&document_id);
                        }
                    }
                }
            }
            "note" => {
                self.move_row("notes", "note", item_id, target_collection_id, now)?;
            }
            "secret" => {
                self.move_row("secrets", "secret", item_id, target_collection_id, now)?;
            }
            "document" => {
                let file_ids: Vec<String> = {
                    let conn = self.conn()?;
                    let mut stmt = conn
                        .prepare("SELECT file_id FROM document_files WHERE document_id = ?1 ORDER BY rowid")
                        .map_err(|e| JidarError::Storage(e.to_string()))?;
                    let rows = stmt
                        .query_map(params![item_id], |r| r.get::<_, String>(0))
                        .map_err(|e| JidarError::Storage(e.to_string()))?;
                    let mut out = Vec::new();
                    for row in rows {
                        out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
                    }
                    out
                };
                let target_key = self.unlock_collection_key(target_collection_id)?;
                let mut rewrapped = Vec::with_capacity(file_ids.len());
                for file_id in &file_ids {
                    let file_key = self.unlock_file_key(&source_collection, file_id)?;
                    let wrapped = aead_encrypt(
                        &target_key,
                        &file_key_aad(self.vault_id(), target_collection_id, file_id),
                        &file_key[..],
                    )?;
                    rewrapped.push((file_id.clone(), wrapped));
                }
                let conn = self.conn()?;
                let tx = conn
                    .unchecked_transaction()
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                tx.execute(
                    "UPDATE documents SET collection_id = ?2, folder_id = NULL, updated_at = ?3 WHERE id = ?1",
                    params![item_id, target_collection_id, now],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                for (file_id, wrapped) in &rewrapped {
                    tx.execute(
                        "UPDATE file_keys SET collection_id = ?2, wrapped_key = ?3 WHERE file_id = ?1",
                        params![file_id, target_collection_id, wrapped],
                    )
                    .map_err(|e| JidarError::Storage(format!("cannot rewrap file key: {e}")))?;
                    tx.execute(
                        "UPDATE files SET collection_id = ?2, folder_id = NULL, updated_at = ?3 WHERE id = ?1",
                        params![file_id, target_collection_id, now],
                    )
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                    tx.execute(
                        "DELETE FROM document_files WHERE file_id = ?1 AND document_id <> ?2",
                        params![file_id, item_id],
                    )
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                    tx.execute(
                        "UPDATE favourites SET collection_id = ?2 WHERE item_type = 'file' AND item_id = ?1",
                        params![file_id, target_collection_id],
                    )
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                    tx.execute(
                        "DELETE FROM item_tags WHERE item_type = 'file' AND item_id = ?1",
                        params![file_id],
                    )
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                    tx.execute(
                        "UPDATE fts_files SET collection_id = ?2 WHERE item_id = ?1",
                        params![file_id, target_collection_id],
                    )
                    .map_err(|e| JidarError::Storage(e.to_string()))?;
                }
                tx.execute(
                    "UPDATE document_files SET collection_id = ?2 WHERE document_id = ?1",
                    params![item_id, target_collection_id],
                )
                .map_err(|e| JidarError::Storage(e.to_string()))?;
                self.finish_move(
                    &tx,
                    "document",
                    "fts_documents",
                    item_id,
                    target_collection_id,
                )?;
                tx.commit()
                    .map_err(|e| JidarError::Storage(format!("cannot move document: {e}")))?;
            }
            "link" => {
                let conn = self.conn()?;
                let hmac: Option<Vec<u8>> = conn
                    .query_row(
                        "SELECT url_hmac FROM links WHERE id = ?1",
                        params![item_id],
                        |r| r.get(0),
                    )
                    .ok()
                    .flatten();
                if let Some(hmac) = hmac {
                    let duplicate: Option<String> = conn
                        .query_row(
                            "SELECT id FROM links WHERE collection_id = ?1 AND url_hmac = ?2 AND deleted_at IS NULL AND id <> ?3 LIMIT 1",
                            params![target_collection_id, hmac, item_id],
                            |r| r.get(0),
                        )
                        .ok();
                    if duplicate.is_some() {
                        return Err(JidarError::Duplicate(
                            "link already saved in the destination collection".into(),
                        ));
                    }
                }
                self.move_row("links", "link", item_id, target_collection_id, now)?;
            }
            _ => return Err(JidarError::NotFound(format!("{item_type} {item_id}"))),
        }
        Ok(())
    }

    fn move_row(
        &self,
        table: &str,
        item_type: &str,
        item_id: &str,
        target_collection_id: &str,
        now: i64,
    ) -> Result<()> {
        let conn = self.conn()?;
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        tx.execute(
            &format!(
                "UPDATE {table} SET collection_id = ?2, folder_id = NULL, updated_at = ?3 WHERE id = ?1"
            ),
            params![item_id, target_collection_id, now],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        self.finish_move(
            &tx,
            item_type,
            &format!("fts_{table}"),
            item_id,
            target_collection_id,
        )?;
        tx.commit()
            .map_err(|e| JidarError::Storage(format!("cannot move {item_type}: {e}")))?;
        Ok(())
    }

    fn finish_move(
        &self,
        tx: &rusqlite::Transaction<'_>,
        item_type: &str,
        fts_table: &str,
        item_id: &str,
        target_collection_id: &str,
    ) -> Result<()> {
        tx.execute(
            &format!(
                "UPDATE favourites SET collection_id = ?2 WHERE item_type = ?1 AND item_id = ?3"
            ),
            params![item_type, target_collection_id, item_id],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        tx.execute(
            "DELETE FROM item_tags WHERE item_type = ?1 AND item_id = ?2",
            params![item_type, item_id],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        tx.execute(
            &format!("UPDATE {fts_table} SET collection_id = ?2 WHERE item_id = ?1"),
            params![item_id, target_collection_id],
        )
        .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use crate::crypto::random_hex;
    use crate::KdfParams;
    use crate::Vault;

    #[test]
    fn move_file_rewraps_its_key_and_updates_associations() {
        let dir = std::env::temp_dir().join(format!(
            "jidar-move-unit-{}",
            random_hex(4)
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let (vault, _phrase) = Vault::create(
            &dir,
            "correct horse battery staple",
            Some(KdfParams::fast_for_tests()),
        )
        .unwrap();
        let session = vault.unlock("correct horse battery staple").unwrap();
        let default = session
            .create_collection("Personal", "home", "#3F6B5C", 0)
            .unwrap();
        let custom = session
            .create_collection("Work", "briefcase", "#5C6BC0", 1)
            .unwrap();
        let file = session
            .import_file(&default.id, "brief.pdf", Some("application/pdf"), b"secret")
            .unwrap();
        let note = session
            .create_note(&default.id, "Note", "body")
            .unwrap();
        let tag = session
            .create_tag(&default.id, "urgent", "#C2453D")
            .unwrap();
        session.add_item_tag("note", &note.id, &tag.id).unwrap();
        session
            .add_favourite(&default.id, "file", &file.id)
            .unwrap();
        let doc = session
            .create_document(
                &default.id,
                None,
                "other",
                "Doc",
                "",
                None,
                None,
                "",
                &[],
            )
            .unwrap();
        session.attach_document_file(&doc.id, &file.id).unwrap();

        let old_wrapped: Vec<u8> = session
            .conn()
            .unwrap()
            .query_row(
                "SELECT wrapped_key FROM file_keys WHERE file_id = ?1",
                [&file.id],
                |r| r.get(0),
            )
            .unwrap();
        session.move_item("file", &file.id, &custom.id).unwrap();
        session.move_item("note", &note.id, &custom.id).unwrap();

        let conn = session.conn().unwrap();
        let (key_collection, new_wrapped): (String, Vec<u8>) = conn
            .query_row(
                "SELECT collection_id, wrapped_key FROM file_keys WHERE file_id = ?1",
                [&file.id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(key_collection, custom.id);
        assert_ne!(old_wrapped, new_wrapped);
        let folder: Option<String> = conn
            .query_row(
                "SELECT folder_id FROM files WHERE id = ?1",
                [&file.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(folder, None);
        let scans: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM document_files WHERE file_id = ?1",
                [&file.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(scans, 0);
        let tags: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM item_tags WHERE item_id = ?1",
                [&note.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(tags, 0);
        let fav_collection: String = conn
            .query_row(
                "SELECT collection_id FROM favourites WHERE item_type = 'file' AND item_id = ?1",
                [&file.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(fav_collection, custom.id);
        assert_eq!(session.read_file(&file.id).unwrap().as_slice(), b"secret");
    }
}
