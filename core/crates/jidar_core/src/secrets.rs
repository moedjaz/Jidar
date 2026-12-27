use rusqlite::params;

use crate::crypto::random_hex;
use crate::db::{meta_aad, open_opt_text, open_text, seal_text};
use crate::error::{JidarError, Result};
use crate::header::{now_unix, PURPOSE_PASSPHRASE};
use crate::keys::unwrap_master_key;
use crate::vault::Session;

pub const SECRET_KINDS: &[&str] = &[
    "password",
    "api_key",
    "access_token",
    "env_var",
    "ssh_key",
    "private_key",
    "recovery_phrase",
    "recovery_code",
    "other",
];

/// A secret entry. `value` is empty in list results and only filled by `reveal_secret`.
#[derive(Clone, PartialEq, Eq)]
pub struct Secret {
    pub id: String,
    pub collection_id: String,
    pub folder_id: Option<String>,
    pub kind: String,
    pub title: String,
    pub username: String,
    pub value: String,
    pub url: String,
    pub notes: String,
    pub expiry: Option<i64>,
    pub deleted_at: Option<i64>,
    pub created_at: i64,
    pub updated_at: i64,
}



impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Secret")
            .field("id", &self.id)
            .field("collection_id", &self.collection_id)
            .field("kind", &self.kind)
            .field("title", &self.title)
            .field("value", &"<redacted>")
            .finish_non_exhaustive()
    }
}

fn validate_kind(kind: &str) -> Result<()> {
    if SECRET_KINDS.contains(&kind) {
        Ok(())
    } else {
        Err(JidarError::Crypto(format!("unknown secret kind: {kind}")))
    }
}

struct SecretFields<'a> {
    kind: &'a str,
    title: &'a str,
    username: &'a str,
    value: &'a str,
    url: &'a str,
    notes: &'a str,
    expiry: Option<i64>,
}

impl Session {
    fn secret_aad(&self, column: &str, secret_id: &str) -> Vec<u8> {
        meta_aad(self.vault_id(), "secrets", column, secret_id)
    }

    fn seal_secret_fields(&self, secret_id: &str, f: &SecretFields<'_>) -> Result<(Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>)> {
        let meta_key = self.master()?.meta_key();
        Ok((
            seal_text(&meta_key, &self.secret_aad("title", secret_id), f.title)?,
            seal_text(&meta_key, &self.secret_aad("username", secret_id), f.username)?,
            seal_text(&meta_key, &self.secret_aad("password", secret_id), f.value)?,
            seal_text(&meta_key, &self.secret_aad("url", secret_id), f.url)?,
            seal_text(&meta_key, &self.secret_aad("notes", secret_id), f.notes)?,
        ))
    }

    fn reindex_secret(&self, secret_id: &str, collection_id: &str, f: &SecretFields<'_>) -> Result<()> {
        let conn = self.conn()?;
        let _ = conn.execute("DELETE FROM fts_secrets WHERE item_id = ?1", params![secret_id]);
        let content = format!("{}\n{}\n{}\n{}", f.title, f.username, f.url, f.notes);
        let _ = conn.execute(
            "INSERT INTO fts_secrets (item_id, collection_id, content) VALUES (?1, ?2, ?3)",
            params![secret_id, collection_id, content],
        );
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    pub fn create_secret(
        &self,
        collection_id: &str,
        folder_id: Option<&str>,
        kind: &str,
        title: &str,
        username: &str,
        value: &str,
        url: &str,
        notes: &str,
        expiry: Option<i64>,
    ) -> Result<Secret> {
        validate_kind(kind)?;
        let _ = self.unlock_collection_key(collection_id)?;
        let id = random_hex(16);
        let fields = SecretFields {
            kind,
            title,
            username,
            value,
            url,
            notes,
            expiry,
        };
        let (title_blob, username_blob, value_blob, url_blob, notes_blob) =
            self.seal_secret_fields(&id, &fields)?;
        let now = now_unix() as i64;
        self.conn()?
            .execute(
                "INSERT INTO secrets (id, collection_id, folder_id, title, username, password, url, notes, deleted_at, created_at, updated_at, kind, expiry)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, NULL, ?9, ?9, ?10, ?11)",
                params![
                    id,
                    collection_id,
                    folder_id,
                    title_blob,
                    username_blob,
                    value_blob,
                    url_blob,
                    notes_blob,
                    now,
                    kind,
                    expiry
                ],
            )
            .map_err(|e| JidarError::Storage(format!("cannot create secret: {e}")))?;
        self.reindex_secret(&id, collection_id, &fields)?;
        Ok(Secret {
            id,
            collection_id: collection_id.to_string(),
            folder_id: folder_id.map(str::to_string),
            kind: kind.to_string(),
            title: title.to_string(),
            username: username.to_string(),
            value: String::new(),
            url: url.to_string(),
            notes: notes.to_string(),
            expiry,
            deleted_at: None,
            created_at: now,
            updated_at: now,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn update_secret(
        &self,
        secret_id: &str,
        folder_id: Option<&str>,
        kind: &str,
        title: &str,
        username: &str,
        value: &str,
        url: &str,
        notes: &str,
        expiry: Option<i64>,
    ) -> Result<Secret> {
        validate_kind(kind)?;
        let fields = SecretFields {
            kind,
            title,
            username,
            value,
            url,
            notes,
            expiry,
        };
        let (title_blob, username_blob, value_blob, url_blob, notes_blob) =
            self.seal_secret_fields(secret_id, &fields)?;
        let conn = self.conn()?;
        let changed = conn
            .execute(
                "UPDATE secrets SET folder_id = ?2, title = ?3, username = ?4, password = ?5, url = ?6, notes = ?7, updated_at = ?8, kind = ?9, expiry = ?10
                 WHERE id = ?1",
                params![
                    secret_id,
                    folder_id,
                    title_blob,
                    username_blob,
                    value_blob,
                    url_blob,
                    notes_blob,
                    now_unix() as i64,
                    kind,
                    expiry
                ],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("secret {secret_id}")));
        }
        let collection_id: String = conn
            .query_row(
                "SELECT collection_id FROM secrets WHERE id = ?1",
                params![secret_id],
                |r| r.get(0),
            )
            .map_err(|_| JidarError::NotFound(format!("secret {secret_id}")))?;
        self.reindex_secret(secret_id, &collection_id, &fields)?;
        self.secret_row(secret_id, false)
    }

    fn secret_row(&self, secret_id: &str, include_value: bool) -> Result<Secret> {
        let meta_key = self.master()?.meta_key();
        let row = self
            .conn()?
            .query_row(
                "SELECT id, collection_id, folder_id, title, username, password, url, notes, deleted_at, created_at, updated_at, kind, expiry
                 FROM secrets WHERE id = ?1",
                params![secret_id],
                |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, Option<String>>(2)?,
                        r.get::<_, Vec<u8>>(3)?,
                        r.get::<_, Option<Vec<u8>>>(4)?,
                        r.get::<_, Option<Vec<u8>>>(5)?,
                        r.get::<_, Option<Vec<u8>>>(6)?,
                        r.get::<_, Option<Vec<u8>>>(7)?,
                        r.get::<_, Option<i64>>(8)?,
                        r.get::<_, i64>(9)?,
                        r.get::<_, i64>(10)?,
                        r.get::<_, String>(11)?,
                        r.get::<_, Option<i64>>(12)?,
                    ))
                },
            )
            .map_err(|_| JidarError::NotFound(format!("secret {secret_id}")))?;
        let (
            id,
            collection_id,
            folder_id,
            title_blob,
            username_blob,
            value_blob,
            url_blob,
            notes_blob,
            deleted_at,
            created_at,
            updated_at,
            kind,
            expiry,
        ) = row;
        let title = open_text(&meta_key, &self.secret_aad("title", &id), &title_blob)?;
        let username = open_opt_text(&meta_key, &self.secret_aad("username", &id), username_blob)?
            .unwrap_or_default();
        let url = open_opt_text(&meta_key, &self.secret_aad("url", &id), url_blob)?.unwrap_or_default();
        let notes = open_opt_text(&meta_key, &self.secret_aad("notes", &id), notes_blob)?.unwrap_or_default();
        let value = if include_value {
            open_opt_text(&meta_key, &self.secret_aad("password", &id), value_blob)?.unwrap_or_default()
        } else {
            String::new()
        };
        Ok(Secret {
            id,
            collection_id,
            folder_id,
            kind,
            title,
            username,
            value,
            url,
            notes,
            expiry,
            deleted_at,
            created_at,
            updated_at,
        })
    }

    pub fn list_secrets(&self, collection_id: &str, include_deleted: bool) -> Result<Vec<Secret>> {
        let ids: Vec<String> = {
            let conn = self.conn()?;
            let sql = if include_deleted {
                "SELECT id FROM secrets WHERE collection_id = ?1 ORDER BY updated_at DESC"
            } else {
                "SELECT id FROM secrets WHERE collection_id = ?1 AND deleted_at IS NULL ORDER BY updated_at DESC"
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
            out.push(self.secret_row(&id, false)?);
        }
        Ok(out)
    }

    /// Re-authenticates the passphrase and returns the decrypted value of a secret.
    pub fn reveal_secret(&self, secret_id: &str, passphrase: &str) -> Result<String> {
        let header = self.header();
        let kek = header.passphrase.kdf.derive_kek(passphrase)?;
        let _ = unwrap_master_key(
            &kek,
            &header.vault_id,
            PURPOSE_PASSPHRASE,
            &header.passphrase.ciphertext,
        )?;
        Ok(self.secret_row(secret_id, true)?.value)
    }

    pub fn delete_secret(&self, secret_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE secrets SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
                params![secret_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("secret {secret_id}")));
        }
        Ok(())
    }

    pub fn restore_secret(&self, secret_id: &str) -> Result<()> {
        let changed = self
            .conn()?
            .execute(
                "UPDATE secrets SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NOT NULL",
                params![secret_id, now_unix() as i64],
            )
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("deleted secret {secret_id}")));
        }
        Ok(())
    }

    pub fn purge_secret(&self, secret_id: &str) -> Result<()> {
        let conn = self.conn()?;
        let changed = conn
            .execute("DELETE FROM secrets WHERE id = ?1", params![secret_id])
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if changed == 0 {
            return Err(JidarError::NotFound(format!("secret {secret_id}")));
        }
        let _ = conn.execute("DELETE FROM fts_secrets WHERE item_id = ?1", params![secret_id]);
        Ok(())
    }
}

