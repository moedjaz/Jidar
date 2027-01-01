use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::crypto::random_hex;
use crate::crypto::aead_decrypt;
use crate::crypto::aead_encrypt;
use crate::db::{meta_aad, open_opt_text, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::files::FileRecord;
use crate::header::now_unix;
use crate::vault::Session;

pub const DOCUMENT_CATEGORIES: &[&str] = &[
    "passport",
    "id_card",
    "driving_licence",
    "certificate",
    "payment_card",
    "financial_document",
    "other",
];

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct DocumentField {
    pub label: String,
    pub value: String,
}

/// A document record. Field values are decrypted from AEAD blobs on read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Document {
    pub id: String,
    pub collection_id: String,
    pub folder_id: Option<String>,
    pub category: String,
    pub title: String,
    pub number: String,
    pub issue_date: Option<i64>,
    pub expiry: Option<i64>,
    pub notes: String,
    pub custom_fields: Vec<DocumentField>,
    pub file_ids: Vec<String>,
    pub attachments: Vec<FileRecord>,
    pub deleted_at: Option<i64>,
    pub created_at: i64,
    pub updated_at: i64,
}

/// An item (document or secret) with an expiry date, for the Expiring soon view.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ExpiringItem {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
    pub expiry: i64,
    pub days_left: i64,
}

fn validate_category(category: &str) -> Result<()> {
    if DOCUMENT_CATEGORIES.contains(&category) {
        Ok(())
    } else {
        Err(JidarError::Crypto(format!("unknown document category: {category}")))
    }
}

struct DocumentFields<'a> {
    title: &'a str,
    number: &'a str,
    notes: &'a str,
    custom_fields: &'a [DocumentField],
}

impl Session {
    fn doc_aad(&self, column: &str, document_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "documents", column, document_id)
    }

    fn seal_document_fields(
        &self,
        document_id: &str,
        f: &DocumentFields<'_>,
    ) -> Result<(Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>)> {
        let meta_key = self.master()?.meta_key();
        let custom_json = serde_json::to_vec(f.custom_fields)
            .map_err(|e| JidarError::Storage(format!("custom fields: {e}")))?;
        Ok((
            seal_text(&meta_key, &self.doc_aad("title", document_id), f.title)?,
            seal_text(&meta_key, &self.doc_aad("number", document_id), f.number)?,
            seal_text(&meta_key, &self.doc_aad("body", document_id), f.notes)?,
            aead_encrypt(&meta_key, &self.doc_aad("custom_fields", document_id), &custom_json)?,
        ))
    }

    fn reindex_document(&self, document_id: &str, collection_id: &str, f: &DocumentFields<'_>) -> Result<()> {
        let conn = self.conn()?;
        let _ = conn.execute("DELETE FROM fts_documents WHERE item_id = ?1", params![document_id]);
        let extra: Vec<String> = f
            .custom_fields
            .iter()
            .map(|c| format!("{} {}", c.label, c.value))
            .collect();
        let attachments = self.document_attachment_names(document_id)?;
        let content = format!(
            "{}\n{}\n{}\n{}\n{}",
            f.title,
            f.number,
            f.notes,
            extra.join(" "),
            attachments.join(" ")
        );
        let _ = conn.execute(
            "INSERT INTO fts_documents (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![document_id, collection_id, content],
        );
        Ok(())
    }

    pub(crate) fn reindex_document_by_id(&self, document_id: &str) -> Result<()> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT collection_id, title, number, body, custom_fields FROM documents WHERE id = ?1",
                params![document_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, Vec<u8>>(1)?,
                        r.get::<_, Option<Vec<u8>>>(2)?,
                        r.get::<_, Vec<u8>>(3)?,
                        r.get::<_, Option<Vec<u8>>>(4)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("document {document_id}")))?;
        let (collection_id, title_blob, number_blob, notes_blob, custom_blob) = row;
        let title = open_text(&meta_key, &self.doc_aad("title", document_id), &title_blob)?;
        let number = open_opt_text(&meta_key, &self.doc_aad("number", document_id), number_blob)?
            .unwrap_or_default();
        let notes = open_text(&meta_key, &self.doc_aad("body", document_id), &notes_blob)?;
        let custom_fields = match custom_blob {
            Some(blob) => {
                let json = aead_decrypt(&meta_key, &self.doc_aad("custom_fields", document_id), &blob)?;
                serde_json::from_slice::<Vec<DocumentField>>(&json).unwrap_or_default()
            }
            None => Vec::new(),
        };
        let fields = DocumentFields {
            title: &title,
            number: &number,
            notes: &notes,
            custom_fields: &custom_fields,
        };
        self.reindex_document(document_id, &collection_id, &fields)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn create_document(
        &self,
        collection_id: &str,
        folder_id: Option<&str>,
        category: &str,
        title: &str,
        number: &str,
        issue_date: Option<i64>,
        expiry: Option<i64>,
        notes: &str,
        custom_fields: &[DocumentField],
    ) -> Result<Document> {
        validate_category(category)?;
        let _ = self.unlock_collection_key(collection_id)?;
        let id = random_hex(16);
        let fields = DocumentFields {
            title,
            number,
            notes,
            custom_fields,
        };
        let (title_blob, number_blob, notes_blob, custom_blob) = self.seal_document_fields(&id, &fields)?;
        let now = now_unix() as i64;
        self.conn()?
            .execute(
                "INSERT INTO documents (id, collection_id, folder_id, title, body, deleted_at, created_at, updated_at, category, number, issue_date, expiry, custom_fields)
                 VALUES (?1, ?2, ?3, ?4, ?5, NULL, ?6, ?6, ?7, ?8, ?9, ?10, ?11)",
                params![
                    id,
                    collection_id,
                    folder_id,
                    title_blob,
                    notes_blob,
                    now,
                    category,
                    number_blob,
                    issue_date,
                    expiry,
                    custom_blob
                ],
            )
            .map_err(|e| JidarError::Storage(format!("cannot create document: {e}")))?;
        self.reindex_document(&id, collection_id, &fields)?;
        Ok(Document {
            id,
            collection_id: collection_id.to_string(),
            folder_id: folder_id.map(str::to_string),
            category: category.to_string(),
            title: title.to_string(),
            number: number.to_string(),
            issue_date,
            expiry,
            notes: notes.to_string(),
            custom_fields: custom_fields.to_vec(),
            file_ids: Vec::new(),
            attachments: Vec::new(),
            deleted_at: None,
            created_at: now,
            updated_at: now,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn update_document(
        &self,
        document_id: &str,
        folder_id: Option<&str>,
        category: &str,
        title: &str,
        number: &str,
        issue_date: Option<i64>,
        expiry: Option<i64>,
        notes: &str,
        custom_fields: &[DocumentField],
    ) -> Result<Document> {
        validate_category(category)?;
        let fields = DocumentFields {
            title,
            number,
            notes,
            custom_fields,
        };
        let (title_blob, number_blob, notes_blob, custom_blob) =
            self.seal_document_fields(document_id, &fields)?;
        let conn = self.conn()?;
        let changed = conn
            .execute(
                "UPDATE documents SET folder_id = ?2, title = ?3, body = ?4, updated_at = ?5, category = ?6, number = ?7, issue_date = ?8, expiry = ?9, custom_fields = ?10
                 WHERE id = ?1",
                params![
                    document_id,
                    folder_id,
                    title_blob,
                    notes_blob,
                    now_unix() as i64,
                    category,
                    number_blob,
                    issue_date,
                    expiry,
                    custom_blob
                ],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("document {document_id}")));
        }
        let collection_id: String = conn
            .query_row(
                "SELECT collection_id FROM documents WHERE id = ?1",
                params![document_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("document {document_id}")))?;
        self.reindex_document(document_id, &collection_id, &fields)?;
        self.document_row(document_id)
    }

    fn document_row(&self, document_id: &str) -> Result<Document> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, folder_id, title, body, deleted_at, created_at, updated_at, category, number, issue_date, expiry, custom_fields
                 FROM documents WHERE id = ?1",
                params![document_id],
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
                        r.get::<_, String>(8)?,
                        r.get::<_, Option<Vec<u8>>>(9)?,
                        r.get::<_, Option<i64>>(10)?,
                        r.get::<_, Option<i64>>(11)?,
                        r.get::<_, Option<Vec<u8>>>(12)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("document {document_id}")))?;
        let (
            id,
            collection_id,
            folder_id,
            title_blob,
            notes_blob,
            deleted_at,
            created_at,
            updated_at,
            category,
            number_blob,
            issue_date,
            expiry,
            custom_blob,
        ) = row;
        let title = open_text(&meta_key, &self.doc_aad("title", &id), &title_blob)?;
        let number =
            open_opt_text(&meta_key, &self.doc_aad("number", &id), number_blob)?.unwrap_or_default();
        let notes = open_text(&meta_key, &self.doc_aad("body", &id), &notes_blob)?;
        let custom_fields = match custom_blob {
            Some(blob) => {
                let json = aead_decrypt(&meta_key, &self.doc_aad("custom_fields", &id), &blob)?;
                serde_json::from_slice::<Vec<DocumentField>>(&json).unwrap_or_default()
            }
            None => Vec::new(),
        };
        let file_ids = self.document_file_ids(&id)?;
        let attachments = self.document_attachments(&id)?;
        Ok(Document {
            id,
            collection_id,
            folder_id,
            category,
            title,
            number,
            issue_date,
            expiry,
            notes,
            custom_fields,
            file_ids,
            attachments,
            deleted_at,
            created_at,
            updated_at,
        })
    }

    fn document_file_ids(&self, document_id: &str) -> Result<Vec<String>> {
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
        Ok(out)
    }

    pub fn list_documents(&self, collection_id: &str, include_deleted: bool) -> Result<Vec<Document>> {
        let ids: Vec<String> = {
            let conn = self.conn()?;
            let sql = if include_deleted {
                "SELECT id FROM documents WHERE collection_id = ?1 ORDER BY updated_at DESC"
            } else {
                "SELECT id FROM documents WHERE collection_id = ?1 AND deleted_at IS NULL ORDER BY updated_at DESC"
            };
            let mut stmt = conn.prepare(sql).map_err(|e| JidarError::Storage(e.to_string()))?;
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
            out.push(self.document_row(&id)?);
        }
        Ok(out)
    }

    /// Attaches an encrypted file from the blob store to a document as a scan.
    /// Attached files are owned by the document and hidden from general Files views.
    pub fn attach_document_file(&self, document_id: &str, file_id: &str) -> Result<()> {
        let conn = self.conn()?;
        let collection_id: String = conn
            .query_row(
                "SELECT collection_id FROM documents WHERE id = ?1",
                params![document_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("document {document_id}")))?;
        let file_collection: String = conn
            .query_row(
                "SELECT collection_id FROM files WHERE id = ?1 AND deleted_at IS NULL",
                params![file_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("file {file_id}")))?;
        if file_collection != collection_id {
            return Err(JidarError::Storage("file and document are in different collections".into()));
        }
        let inserted = conn
            .execute(
                "INSERT OR IGNORE INTO document_files (document_id, file_id, collection_id) VALUES (?1, ?2, ?3)",
                params![document_id, file_id, collection_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if inserted > 0 {
            let _ = conn.execute(
                "UPDATE documents SET updated_at = ?2 WHERE id = ?1",
                params![document_id, now_unix() as i64],
            );
        }
        self.reindex_document_by_id(document_id)?;
        Ok(())
    }

    pub fn detach_document_file(&self, document_id: &str, file_id: &str) -> Result<()> {
        let conn = self.conn()?;
        let changed = conn
            .execute(
                "DELETE FROM document_files WHERE document_id = ?1 AND file_id = ?2",
                params![document_id, file_id],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed > 0 {
            let _ = conn.execute(
                "UPDATE documents SET updated_at = ?2 WHERE id = ?1",
                params![document_id, now_unix() as i64],
            );
        }
        if changed > 0 {
            self.reindex_document_by_id(document_id)?;
        }
        Ok(())
    }

    pub fn delete_document(&self, document_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE documents SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
                params![document_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("document {document_id}")));
        }
        Ok(())
    }

    pub fn restore_document(&self, document_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE documents SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NOT NULL",
                params![document_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("deleted document {document_id}")));
        }
        Ok(())
    }

    pub fn purge_document(&self, document_id: &str) -> Result<()> {
        let owned_files: Vec<String> = {
            let conn = self.conn()?;
            let mut stmt = conn
                .prepare(
                    "SELECT df.file_id FROM document_files df
                     WHERE df.document_id = ?1
                       AND NOT EXISTS (
                         SELECT 1 FROM document_files other
                         WHERE other.file_id = df.file_id AND other.document_id <> ?1
                       )
                     ORDER BY df.rowid",
                )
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
        let conn = self.conn()?;
        let changed = conn
            .execute("DELETE FROM documents WHERE id = ?1", params![document_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("document {document_id}")));
        }
        let _ = conn.execute("DELETE FROM fts_documents WHERE item_id = ?1", params![document_id]);
        let _ = conn.execute(
            "DELETE FROM favourites WHERE item_type = 'document' AND item_id = ?1",
            params![document_id],
        );
        let _ = conn.execute(
            "DELETE FROM item_tags WHERE item_type = 'document' AND item_id = ?1",
            params![document_id],
        );
        for file_id in owned_files {
            self.purge_file(&file_id)?;
        }
        Ok(())
    }

    /// Documents and secrets in a collection that expire within `within_days`
    /// (including already-overdue items), sorted by expiry ascending.
    pub fn expiring_items(&self, collection_id: &str, within_days: i64) -> Result<Vec<ExpiringItem>> {
        let now = now_unix() as i64;
        let cutoff = now.saturating_add(within_days.max(0).saturating_mul(86_400));
        let mut out = Vec::new();

        for doc in self.list_documents(collection_id, false)? {
            if let Some(expiry) = doc.expiry {
                if expiry <= cutoff {
                    out.push(ExpiringItem {
                        item_type: "document".into(),
                        item_id: doc.id.clone(),
                        title: doc.title.clone(),
                        expiry,
                        days_left: (expiry - now).div_euclid(86_400),
                    });
                }
            }
        }
        for secret in self.list_secrets(collection_id, false)? {
            if let Some(expiry) = secret.expiry {
                if expiry <= cutoff {
                    out.push(ExpiringItem {
                        item_type: "secret".into(),
                        item_id: secret.id.clone(),
                        title: secret.title.clone(),
                        expiry,
                        days_left: (expiry - now).div_euclid(86_400),
                    });
                }
            }
        }
        out.sort_by_key(|i| (i.expiry, i.title.clone()));
        Ok(out)
    }
}
