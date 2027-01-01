use rusqlite::params;
use zeroize::Zeroizing;

use crate::blob::{BlobMeta, BlobStore};
use crate::db::{meta_aad, open_opt_text, open_text, seal_opt_text, seal_text};
use crate::crypto::{hkdf_derive, random_hex};
use crate::error::{JidarError, Result};
use crate::header::{now_unix, BLOBS_DIR};
use crate::vault::Session;

/// A stored file's metadata. `name` and `mime_type` are decrypted on read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileRecord {
    pub id: String,
    pub collection_id: String,
    pub name: String,
    pub mime_type: Option<String>,
    pub size_bytes: i64,
    pub chunk_count: i64,
    pub chunk_size: i64,
    pub thumbnail_blob_id: Option<String>,
    pub deleted_at: Option<i64>,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Session {
    pub(crate) fn blob_store(&self) -> BlobStore {
        BlobStore::new(self.vault_dir().join(BLOBS_DIR))
    }

    pub(crate) fn file_aad(&self, column: &str, file_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "files", column, file_id)
    }

    /// Encrypts `data` into the blob store and records the file with its wrapped key.
    pub fn import_file(
        &self,
        collection_id: &str,
        name: &str,
        mime_type: Option<&str>,
        data: &[u8],
    ) -> Result<FileRecord> {
        self.import_file_record(collection_id, None, name, mime_type, data)
    }

    /// Imports an image directly as a document-owned attachment: one encrypted
    /// blob and one file row linked to the document in the same transaction.
    pub fn import_document_image(
        &self,
        document_id: &str,
        name: &str,
        mime_type: Option<&str>,
        data: &[u8],
    ) -> Result<FileRecord> {
        let collection_id: String = self
            .conn()?
            .query_row(
                "SELECT collection_id FROM documents WHERE id = ?1 AND deleted_at IS NULL",
                params![document_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("document {document_id}")))?;
        let record =
            self.import_file_record(&collection_id, Some(document_id), name, mime_type, data)?;
        let _ = self.conn()?.execute(
            "UPDATE documents SET updated_at = ?2 WHERE id = ?1",
            params![document_id, now_unix() as i64],
        );
        self.reindex_document_by_id(document_id)?;
        Ok(record)
    }

    fn import_file_record(
        &self,
        collection_id: &str,
        document_id: Option<&str>,
        name: &str,
        mime_type: Option<&str>,
        data: &[u8],
    ) -> Result<FileRecord> {
        let _ = self.unlock_collection_key(collection_id)?;
        let meta_key = self.master()?.meta_key();
        let file_id = random_hex(16);
        let file_key = crate::crypto::random_key();

        let blob_meta = self.blob_store().write(&file_key, &file_id, data)?;

        let name_blob = seal_text(&meta_key, &self.file_aad("name", &file_id), name)?;
        let mime_blob = seal_opt_text(&meta_key, &self.file_aad("mime_type", &file_id), mime_type)?;
        let now = now_unix() as i64;

        let conn = self.conn()?;
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        tx.execute(
            "INSERT INTO files (id, collection_id, name, mime_type, size_bytes, chunk_count, chunk_size, blob_hash, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?9)",
            params![
                file_id,
                collection_id,
                name_blob,
                mime_blob,
                blob_meta.plaintext_len as i64,
                blob_meta.chunk_count as i64,
                blob_meta.chunk_size as i64,
                blob_meta.hash.to_vec(),
                now
            ],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record file: {e}")))?;

        if let Err(e) = self.store_file_key(&tx, collection_id, &file_id, &file_key) {
            let _ = self.blob_store().delete(&file_id);
            return Err(e);
        }
        if let Some(document_id) = document_id {
            if let Err(e) = tx.execute(
                "INSERT OR IGNORE INTO document_files (document_id, file_id, collection_id) VALUES (?1, ?2, ?3)",
                params![document_id, file_id, collection_id],
            ) {
                let _ = tx.rollback();
                let _ = self.blob_store().delete(&file_id);
                return Err(JidarError::Storage(format!("cannot attach image: {e}")));
            }
        }
        tx.commit()
            .map_err(|e| JidarError::Storage(format!("cannot commit file import: {e}")))?;

        let _ = self.conn()?.execute(
            "INSERT INTO fts_files (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![file_id, collection_id, name],
        );

        Ok(FileRecord {
            id: file_id,
            collection_id: collection_id.to_string(),
            name: name.to_string(),
            mime_type: mime_type.map(str::to_string),
            size_bytes: blob_meta.plaintext_len as i64,
            chunk_count: blob_meta.chunk_count as i64,
            chunk_size: blob_meta.chunk_size as i64,
            thumbnail_blob_id: None,
            deleted_at: None,
            created_at: now,
            updated_at: now,
        })
    }

    fn file_location(&self, file_id: &str) -> Result<(String, BlobMeta)> {
        let row = self
            .conn()?
            .query_row(
                "SELECT collection_id, size_bytes, chunk_count, chunk_size, blob_hash FROM files WHERE id = ?1",
                params![file_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, i64>(1)?,
                        r.get::<_, i64>(2)?,
                        r.get::<_, i64>(3)?,
                        r.get::<_, Vec<u8>>(4)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
        let (collection_id, size_bytes, chunk_count, chunk_size, hash_vec) = row;
        if hash_vec.len() != 32 {
            return Err(JidarError::Integrity);
        }
        let mut hash = [0u8; 32];
        hash.copy_from_slice(&hash_vec);
        Ok((
            collection_id,
            BlobMeta {
                id: file_id.to_string(),
                chunk_count: chunk_count as u64,
                chunk_size: chunk_size as usize,
                plaintext_len: size_bytes as u64,
                hash,
            },
        ))
    }

    /// Decrypts and verifies a whole file.
    pub fn read_file(&self, file_id: &str) -> Result<Zeroizing<Vec<u8>>> {
        let (collection_id, meta) = self.file_location(file_id)?;
        let file_key = self.unlock_file_key(&collection_id, file_id)?;
        self.blob_store().read(&file_key, &meta)
    }

    /// Decrypts only the requested byte range, touching only the overlapping chunks.
    pub fn read_file_range(
        &self,
        file_id: &str,
        offset: u64,
        len: u64,
    ) -> Result<Zeroizing<Vec<u8>>> {
        let (collection_id, meta) = self.file_location(file_id)?;
        let file_key = self.unlock_file_key(&collection_id, file_id)?;
        self.blob_store().read_range(&file_key, &meta, offset, len)
    }

    /// Returns the decrypted name, MIME type and plaintext length for an active file.
    pub fn file_stream_info(&self, file_id: &str) -> Result<(String, String, u64)> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT name, mime_type, size_bytes FROM files WHERE id = ?1 AND deleted_at IS NULL",
                params![file_id],
                |r| {
                    Ok((
                        r.get::<_, Vec<u8>>(0)?,
                        r.get::<_, Option<Vec<u8>>>(1)?,
                        r.get::<_, i64>(2)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
        let (name_blob, mime_blob, size_bytes) = row;
        let name = open_text(&meta_key, &self.file_aad("name", file_id), &name_blob)?;
        let mime = open_opt_text(&meta_key, &self.file_aad("mime_type", file_id), mime_blob)?
            .unwrap_or_default();
        let size = u64::try_from(size_bytes).map_err(|_| JidarError::Integrity)?;
        Ok((name, mime, size))
    }

    /// Verifies every chunk and the keyed digest of a file.
    pub fn verify_file(&self, file_id: &str) -> Result<()> {
        let (collection_id, meta) = self.file_location(file_id)?;
        let file_key = self.unlock_file_key(&collection_id, file_id)?;
        self.blob_store().verify(&file_key, &meta)
    }

    fn file_thumbnail_key(&self) -> Result<Zeroizing<[u8; crate::crypto::KEY_LEN]>> {
        Ok(hkdf_derive(
            self.master()?.as_bytes(),
            b"jidar/file-thumbnail-key/v1",
        ))
    }

    /// Encrypts a display thumbnail into the blob store and links it to the file.
    /// The thumbnail is small, derived-key encrypted like link thumbnails, and
    /// never written to disk in plaintext.
    pub fn set_file_thumbnail(&self, file_id: &str, data: &[u8]) -> Result<()> {
        if data.is_empty() {
            return Err(JidarError::Storage("thumbnail is empty".into()));
        }
        if data.len() > MAX_FILE_THUMBNAIL_BYTES {
            return Err(JidarError::Storage("thumbnail is too large".into()));
        }
        let old: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM files WHERE id = ?1",
                params![file_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
        let key = self.file_thumbnail_key()?;
        let blob_id = random_hex(16);
        self.blob_store().write(&key, &blob_id, data)?;
        let changed = self
            .conn()?
            .execute(
                "UPDATE files SET thumbnail_blob_id = ?2 WHERE id = ?1",
                params![file_id, blob_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            let _ = self.blob_store().delete(&blob_id);
            return Err(JidarError::NotFound(format!("file {file_id}")));
        }
        if let Some(old_id) = old {
            let _ = self.blob_store().delete(&old_id);
        }
        Ok(())
    }

    /// Decrypts the stored thumbnail for a file, or `None` when it has none.
    pub fn read_file_thumbnail(&self, file_id: &str) -> Result<Option<Vec<u8>>> {
        let blob_id: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM files WHERE id = ?1",
                params![file_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
        let Some(blob_id) = blob_id else {
            return Ok(None);
        };
        let key = self.file_thumbnail_key()?;
        let data = self.blob_store().read_by_id(&key, &blob_id)?;
        Ok(Some(data.to_vec()))
    }

    pub(crate) fn file_record(&self, file_id: &str) -> Result<Option<FileRecord>> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, name, mime_type, size_bytes, chunk_count, chunk_size, thumbnail_blob_id, deleted_at, created_at, updated_at
                 FROM files WHERE id = ?1",
                params![file_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, Vec<u8>>(2)?,
                        r.get::<_, Option<Vec<u8>>>(3)?,
                        r.get::<_, i64>(4)?,
                        r.get::<_, i64>(5)?,
                        r.get::<_, i64>(6)?,
                        r.get::<_, Option<String>>(7)?,
                        r.get::<_, Option<i64>>(8)?,
                        r.get::<_, i64>(9)?,
                        r.get::<_, i64>(10)?,
                    ))
                },
            )
            .ok();
        let Some((
            id,
            collection_id,
            name_blob,
            mime_blob,
            size_bytes,
            chunk_count,
            chunk_size,
            thumbnail_blob_id,
            deleted_at,
            created_at,
            updated_at,
        )) = row
        else {
            return Ok(None);
        };
        let name = open_text(&meta_key, &self.file_aad("name", &id), &name_blob)?;
        let mime_type = open_opt_text(&meta_key, &self.file_aad("mime_type", &id), mime_blob)?;
        Ok(Some(FileRecord {
            id,
            collection_id,
            name,
            mime_type,
            size_bytes,
            chunk_count,
            chunk_size,
            thumbnail_blob_id,
            deleted_at,
            created_at,
            updated_at,
        }))
    }

    pub(crate) fn document_attachments(&self, document_id: &str) -> Result<Vec<FileRecord>> {
        let ids: Vec<String> = {
            let conn = self.conn()?;
            let mut stmt = conn
                .prepare("SELECT file_id FROM document_files WHERE document_id = ?1 ORDER BY rowid")
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let rows = stmt
                .query_map(params![document_id], |r| r.get::<_, String>(0))
                .map_err(|e| JidarError::Storage(e.to_string()))?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
            }
            out
        };
        let mut out = Vec::new();
        for id in ids {
            if let Some(record) = self.file_record(&id)? {
                if record.deleted_at.is_none() {
                    out.push(record);
                }
            }
        }
        Ok(out)
    }

    pub(crate) fn document_attachment_names(&self, document_id: &str) -> Result<Vec<String>> {
        Ok(self
            .document_attachments(document_id)?
            .into_iter()
            .map(|f| f.name)
            .collect())
    }

    pub(crate) fn linked_document_ids(&self, file_id: &str) -> Result<Vec<String>> {
        let conn = self.conn()?;
        let mut stmt = conn
            .prepare("SELECT document_id FROM document_files WHERE file_id = ?1 ORDER BY rowid")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![file_id], |r| r.get::<_, String>(0))
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| JidarError::Storage(e.to_string()))?);
        }
        Ok(out)
    }

    pub(crate) fn reindex_linked_documents(&self, file_id: &str) -> Result<()> {
        for document_id in self.linked_document_ids(file_id)? {
            self.reindex_document_by_id(&document_id)?;
        }
        Ok(())
    }

    pub fn list_files(
        &self,
        collection_id: &str,
        include_deleted: bool,
    ) -> Result<Vec<FileRecord>> {
        let meta_key = self.master()?.meta_key();
        let conn = self.conn()?;
        // Files attached to a document are owned by that document and stay out of
        // general file listings. Deleted attachments still surface in Trash so
        // restore and purge keep working.
        let sql = if include_deleted {
            "SELECT f.id, f.collection_id, f.name, f.mime_type, f.size_bytes, f.chunk_count, f.chunk_size, f.thumbnail_blob_id, f.deleted_at, f.created_at, f.updated_at
             FROM files f
             WHERE f.collection_id = ?1
               AND (f.deleted_at IS NOT NULL OR NOT EXISTS (SELECT 1 FROM document_files df WHERE df.file_id = f.id))
             ORDER BY f.created_at DESC"
        } else {
            "SELECT f.id, f.collection_id, f.name, f.mime_type, f.size_bytes, f.chunk_count, f.chunk_size, f.thumbnail_blob_id, f.deleted_at, f.created_at, f.updated_at
             FROM files f
             WHERE f.collection_id = ?1 AND f.deleted_at IS NULL
               AND NOT EXISTS (SELECT 1 FROM document_files df WHERE df.file_id = f.id)
             ORDER BY f.created_at DESC"
        };
        let mut stmt = conn.prepare(sql).map_err(|e| JidarError::Storage(e.to_string()))?;
        let rows = stmt
            .query_map(params![collection_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Vec<u8>>(2)?,
                    r.get::<_, Option<Vec<u8>>>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, Option<String>>(7)?,
                    r.get::<_, Option<i64>>(8)?,
                    r.get::<_, i64>(9)?,
                    r.get::<_, i64>(10)?,
                ))
            })
            .map_err(|e| JidarError::Storage(e.to_string()))?;

        let mut out = Vec::new();
        for row in rows {
            let (
                id,
                collection_id,
                name_blob,
                mime_blob,
                size_bytes,
                chunk_count,
                chunk_size,
                thumbnail_blob_id,
                deleted_at,
                created_at,
                updated_at,
            ) = row.map_err(|e| JidarError::Storage(e.to_string()))?;
            let name = open_text(&meta_key, &self.file_aad("name", &id), &name_blob)?;
            let mime_type = open_opt_text(&meta_key, &self.file_aad("mime_type", &id), mime_blob)?;
            out.push(FileRecord {
                id,
                collection_id,
                name,
                mime_type,
                size_bytes,
                chunk_count,
                chunk_size,
                thumbnail_blob_id,
                deleted_at,
                created_at,
                updated_at,
            });
        }
        Ok(out)
    }

    /// Moves a file to recently deleted.
    pub fn delete_file(&self, file_id: &str) -> Result<()> {
        let now = now_unix() as i64;
        let changed = self
            .conn()?
            .execute(
                "UPDATE files SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
                params![file_id, now],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("file {file_id}")));
        }
        self.reindex_linked_documents(file_id)?;
        Ok(())
    }

    /// Restores a file from recently deleted.
    pub fn restore_file(&self, file_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE files SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NOT NULL",
                params![file_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("deleted file {file_id}")));
        }
        self.reindex_linked_documents(file_id)?;
        Ok(())
    }

    /// Permanently removes a file record, its wrapped key, its thumbnail blob and
    /// its encrypted blob.
    pub fn purge_file(&self, file_id: &str) -> Result<()> {
        let linked_docs = self.linked_document_ids(file_id)?;
        let thumb: Option<String> = self
            .conn()?
            .query_row(
                "SELECT thumbnail_blob_id FROM files WHERE id = ?1",
                params![file_id],
                |r| r.get(0),
            )
            .ok()
            .flatten();
        let changed = self
            .conn()?
            .execute("DELETE FROM files WHERE id = ?1", params![file_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("file {file_id}")));
        }
        self.blob_store().delete(file_id)?;
        if let Some(id) = thumb {
            let _ = self.blob_store().delete(&id);
        }
        let conn = self.conn()?;
        let _ = conn.execute("DELETE FROM fts_files WHERE item_id = ?1", params![file_id]);
        let _ = conn.execute(
            "DELETE FROM favourites WHERE item_type = 'file' AND item_id = ?1",
            params![file_id],
        );
        let _ = conn.execute(
            "DELETE FROM item_tags WHERE item_type = 'file' AND item_id = ?1",
            params![file_id],
        );
        for document_id in linked_docs {
            self.reindex_document_by_id(&document_id)?;
        }
        Ok(())
    }

    /// Renames a file (the encrypted name is re-sealed).
    pub fn rename_file(&self, file_id: &str, new_name: &str) -> Result<()> {
        let meta_key = self.master()?.meta_key();
        let name_blob = seal_text(&meta_key, &self.file_aad("name", file_id), new_name)?;
        let conn = self.conn()?;
        let changed = conn
            .execute(
                "UPDATE files SET name = ?2, updated_at = ?3 WHERE id = ?1",
                params![file_id, name_blob, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("file {file_id}")));
        }
        let collection_id: Option<String> = conn
            .query_row("SELECT collection_id FROM files WHERE id = ?1", params![file_id], |r| r.get(0))
            .ok();
        if let Some(collection_id) = collection_id {
            let _ = conn.execute("DELETE FROM fts_files WHERE item_id = ?1", params![file_id]);
            let _ = conn.execute(
                "INSERT INTO fts_files (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
                params![file_id, collection_id, new_name],
            );
        }
        self.reindex_linked_documents(file_id)?;
        Ok(())
    }

    /// Moves a file into a folder, or to the collection root when `folder_id` is `None`.
    pub fn move_file(&self, file_id: &str, folder_id: Option<&str>) -> Result<()> {
        if let Some(folder) = folder_id {
            let file_collection: String = self
                .conn()?
                .query_row(
                    "SELECT collection_id FROM files WHERE id = ?1",
                    params![file_id],
                    |r| r.get(0),
                )
                .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
            let folder_collection: Option<String> = self
                .conn()?
                .query_row(
                    "SELECT collection_id FROM folders WHERE id = ?1",
                    params![folder],
                    |r| r.get(0),
                )
                .ok();
            if folder_collection.as_deref() != Some(file_collection.as_str()) {
                return Err(JidarError::NotFound(format!("folder {folder}")));
            }
        }
        let changed = self
            .conn()?
            .execute(
                "UPDATE files SET folder_id = ?2, updated_at = ?3 WHERE id = ?1",
                params![file_id, folder_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("file {file_id}")));
        }
        Ok(())
    }

    /// Decrypts a file and writes its plaintext to `destination` on explicit user request.
    pub fn export_file(&self, file_id: &str, destination: &str) -> Result<()> {
        let plaintext = self.read_file(file_id)?;
        crate::fsutil::write_atomic_relaxed(
            std::path::Path::new(destination),
            &plaintext[..],
            "cannot export file",
        )
    }

    /// Total encrypted size and item counts for a collection.
    pub fn storage_usage(&self, collection_id: &str) -> Result<StorageUsage> {
        let conn = self.conn()?;
        let used_bytes: i64 = conn
            .query_row(
                "SELECT COALESCE(SUM(size_bytes), 0) FROM files WHERE collection_id = ?1 AND deleted_at IS NULL",
                params![collection_id],
                |r| r.get(0),
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let file_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM files WHERE collection_id = ?1 AND deleted_at IS NULL",
                params![collection_id],
                |r| r.get(0),
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        let note_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM notes WHERE collection_id = ?1 AND deleted_at IS NULL",
                params![collection_id],
                |r| r.get(0),
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        Ok(StorageUsage {
            used_bytes,
            file_count,
            note_count,
        })
    }
}

/// Display thumbnails are bounded so a card cannot push an arbitrary blob into the vault.
const MAX_FILE_THUMBNAIL_BYTES: usize = 4 * 1024 * 1024;

/// Aggregate storage figures for a collection.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StorageUsage {
    pub used_bytes: i64,
    pub file_count: i64,
    pub note_count: i64,
}
