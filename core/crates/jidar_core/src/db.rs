use std::path::Path;

use rusqlite::Connection;

use crate::crypto::{aad, aead_decrypt, aead_encrypt, hex_encode, KEY_LEN};
use crate::error::{JidarError, Result};

pub const SCHEMA_VERSION: u32 = 6;

/// v6: personal reminders (encrypted title and note, optional linked item and a
/// done flag), scoped to a collection like notes.
pub const SCHEMA_V6: &str = r#"
CREATE TABLE reminders (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  title BLOB NOT NULL,
  note BLOB NOT NULL,
  remind_at INTEGER NOT NULL,
  item_type TEXT NOT NULL DEFAULT '',
  item_id TEXT NOT NULL DEFAULT '',
  done INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX idx_reminders_collection ON reminders(collection_id, remind_at);
"#;

/// v5: a vault anchor (vault_id, header epoch and header digest) stored inside the
/// encrypted database so a missing database or a rolled-back header fails closed.
pub const SCHEMA_V5: &str = r#"
CREATE TABLE vault_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
"#;

/// v4: link kinds, duplicate-detection HMACs, enrichment status, thumbnails and vault settings.
pub const SCHEMA_V4: &str = r#"
ALTER TABLE links ADD COLUMN kind TEXT NOT NULL DEFAULT 'web_page';
ALTER TABLE links ADD COLUMN url_hmac BLOB;
ALTER TABLE links ADD COLUMN status TEXT NOT NULL DEFAULT 'pending';
ALTER TABLE links ADD COLUMN thumbnail_blob_id TEXT;
CREATE INDEX idx_links_collection_hmac ON links(collection_id, url_hmac);
CREATE INDEX idx_links_collection ON links(collection_id, deleted_at);
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
"#;

/// v3: document categories, number/dates/custom fields, attached scans and a search index.
pub const SCHEMA_V3: &str = r#"
ALTER TABLE documents ADD COLUMN category TEXT NOT NULL DEFAULT 'other';
ALTER TABLE documents ADD COLUMN number BLOB;
ALTER TABLE documents ADD COLUMN issue_date INTEGER;
ALTER TABLE documents ADD COLUMN expiry INTEGER;
ALTER TABLE documents ADD COLUMN custom_fields BLOB;
CREATE TABLE document_files (
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  collection_id TEXT NOT NULL,
  PRIMARY KEY (document_id, file_id)
);
CREATE VIRTUAL TABLE fts_documents USING fts5(item_id UNINDEXED, collection_id UNINDEXED, content, tokenize='unicode61');
"#;

/// v2: secret kinds and expiry on the secrets table, plus a search index for secrets.
pub const SCHEMA_V2: &str = r#"
ALTER TABLE secrets ADD COLUMN kind TEXT NOT NULL DEFAULT 'password';
ALTER TABLE secrets ADD COLUMN expiry INTEGER;
CREATE VIRTUAL TABLE fts_secrets USING fts5(item_id UNINDEXED, collection_id UNINDEXED, content, tokenize='unicode61');
"#;

pub const SCHEMA_V1: &str = r#"
CREATE TABLE collections (
  id TEXT PRIMARY KEY,
  name BLOB NOT NULL,
  icon BLOB NOT NULL,
  colour BLOB NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  wrapped_key BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE folders (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
  name BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE files (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  name BLOB NOT NULL,
  mime_type BLOB,
  size_bytes INTEGER NOT NULL,
  chunk_count INTEGER NOT NULL,
  chunk_size INTEGER NOT NULL,
  blob_hash BLOB NOT NULL,
  thumbnail_blob_id TEXT,
  deleted_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE file_keys (
  file_id TEXT PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
  collection_id TEXT NOT NULL,
  wrapped_key BLOB NOT NULL
);
CREATE TABLE notes (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  title BLOB NOT NULL,
  body BLOB NOT NULL,
  deleted_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE documents (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  title BLOB NOT NULL,
  body BLOB NOT NULL,
  deleted_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE secrets (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  title BLOB NOT NULL,
  username BLOB,
  password BLOB,
  url BLOB,
  notes BLOB,
  deleted_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE links (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  url BLOB NOT NULL,
  title BLOB,
  metadata BLOB,
  notes BLOB,
  deleted_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE tags (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  name BLOB NOT NULL,
  colour BLOB,
  created_at INTEGER NOT NULL
);
CREATE TABLE item_tags (
  tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
  item_type TEXT NOT NULL,
  item_id TEXT NOT NULL,
  collection_id TEXT NOT NULL,
  PRIMARY KEY (tag_id, item_type, item_id)
);
CREATE TABLE favourites (
  item_type TEXT NOT NULL,
  item_id TEXT NOT NULL,
  collection_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (item_type, item_id)
);
CREATE TABLE smart_folders (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  name BLOB NOT NULL,
  query BLOB NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE TABLE activity (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collection_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  summary BLOB,
  at INTEGER NOT NULL
);
CREATE TABLE sync_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collection_id TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  op TEXT NOT NULL,
  payload BLOB,
  created_at INTEGER NOT NULL
);
CREATE VIRTUAL TABLE fts_files USING fts5(item_id UNINDEXED, collection_id UNINDEXED, content, tokenize='unicode61');
CREATE VIRTUAL TABLE fts_notes USING fts5(item_id UNINDEXED, collection_id UNINDEXED, content, tokenize='unicode61');
CREATE VIRTUAL TABLE fts_links USING fts5(item_id UNINDEXED, collection_id UNINDEXED, content, tokenize='unicode61');
"#;

pub fn open_encrypted(path: &Path, db_key: &[u8; KEY_LEN]) -> Result<Connection> {
    if !path.exists() {
        return Err(JidarError::VaultDatabaseMissing(path.display().to_string()));
    }
    let conn = Connection::open_with_flags(
        path,
        rusqlite::OpenFlags::SQLITE_OPEN_READ_WRITE | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| JidarError::Storage(format!("cannot open database: {e}")))?;
    configure(&conn, db_key)?;
    Ok(conn)
}

/// Creates a brand-new encrypted database file.
pub fn create_encrypted(path: &Path, db_key: &[u8; KEY_LEN]) -> Result<Connection> {
    let conn = Connection::open_with_flags(
        path,
        rusqlite::OpenFlags::SQLITE_OPEN_READ_WRITE
            | rusqlite::OpenFlags::SQLITE_OPEN_CREATE
            | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| JidarError::Storage(format!("cannot create database: {e}")))?;
    configure(&conn, db_key)?;
    Ok(conn)
}

fn configure(conn: &Connection, db_key: &[u8; KEY_LEN]) -> Result<()> {
    let hex = hex_encode(db_key);
    conn.execute_batch(&format!("PRAGMA key = \"x'{hex}'\";"))
        .map_err(|e| JidarError::Storage(format!("cannot set database key: {e}")))?;
    conn.execute_batch("PRAGMA foreign_keys = ON;")
        .map_err(|e| JidarError::Storage(format!("cannot configure database: {e}")))?;
    // SQLCipher clears key material and plaintext pages from memory aggressively.
    let _ = conn.execute_batch("PRAGMA cipher_memory_security = ON;");
    conn.query_row("SELECT count(*) FROM sqlite_master", [], |r| {
        r.get::<_, i64>(0)
    })
    .map_err(|e| JidarError::Storage(format!("cannot read encrypted database: {e}")))?;
    Ok(())
}

/// Applies pending schema migrations and returns the resulting schema version.
pub fn migrate(conn: &Connection) -> Result<u32> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at INTEGER NOT NULL);",
    )
    .map_err(|e| JidarError::Storage(format!("cannot prepare migrations: {e}")))?;

    let current: i64 = conn
        .query_row(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations",
            [],
            |r| r.get(0),
        )
        .map_err(|e| JidarError::Storage(format!("cannot read schema version: {e}")))?;

    if current < 1 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V1) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v1 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (1, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    if current < 2 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V2) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v2 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (2, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    if current < 3 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V3) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v3 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (3, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    if current < 4 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V4) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v4 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (4, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    if current < 5 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V5) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v5 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (5, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    if current < 6 {
        conn.execute_batch("BEGIN IMMEDIATE;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
        if let Err(e) = conn.execute_batch(SCHEMA_V6) {
            let _ = conn.execute_batch("ROLLBACK;");
            return Err(JidarError::Storage(format!("schema v6 failed: {e}")));
        }
        conn.execute(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (6, ?1)",
            [crate::header::now_unix() as i64],
        )
        .map_err(|e| JidarError::Storage(format!("cannot record schema version: {e}")))?;
        conn.execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string()))?;
    }

    Ok(SCHEMA_VERSION)
}

/// Reads one value from the vault anchor table.
pub fn meta_get(conn: &Connection, key: &str) -> Result<Option<String>> {
    match conn.query_row(
        "SELECT value FROM vault_meta WHERE key = ?1",
        [key],
        |r| r.get::<_, String>(0),
    ) {
        Ok(v) => Ok(Some(v)),
        Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
        Err(e) => Err(JidarError::Storage(format!("cannot read vault metadata: {e}"))),
    }
}

/// Writes one value into the vault anchor table.
pub fn meta_set(conn: &Connection, key: &str, value: &str) -> Result<()> {
    conn.execute(
        "INSERT INTO vault_meta (key, value) VALUES (?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        rusqlite::params![key, value],
    )
    .map_err(|e| JidarError::Storage(format!("cannot write vault metadata: {e}")))?;
    Ok(())
}

/// Removes one value from the vault anchor table.
pub fn meta_delete(conn: &Connection, key: &str) -> Result<()> {
    conn.execute("DELETE FROM vault_meta WHERE key = ?1", [key])
        .map_err(|e| JidarError::Storage(format!("cannot write vault metadata: {e}")))?;
    Ok(())
}

pub fn schema_version(conn: &Connection) -> Result<u32> {
    let current: i64 = conn
        .query_row(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations",
            [],
            |r| r.get(0),
        )
        .map_err(|e| JidarError::Storage(format!("cannot read schema version: {e}")))?;
    Ok(current as u32)
}

/// AAD binding an encrypted metadata column to its vault, table, column, and row.
pub(crate) fn meta_aad(vault_id: &str, table: &str, column: &str, row_id: &str) -> Vec<u8> {
    aad(&[
        b"jidar.meta.v1",
        vault_id.as_bytes(),
        table.as_bytes(),
        column.as_bytes(),
        row_id.as_bytes(),
    ])
}

pub(crate) fn seal_text(key: &[u8; KEY_LEN], aad: &[u8], text: &str) -> Result<Vec<u8>> {
    aead_encrypt(key, aad, text.as_bytes())
}

pub(crate) fn open_text(key: &[u8; KEY_LEN], aad: &[u8], blob: &[u8]) -> Result<String> {
    let pt = aead_decrypt(key, aad, blob)?;
    String::from_utf8(pt.to_vec()).map_err(|_| JidarError::Integrity)
}

pub(crate) fn seal_opt_text(
    key: &[u8; KEY_LEN],
    aad: &[u8],
    text: Option<&str>,
) -> Result<Option<Vec<u8>>> {
    match text {
        Some(t) => Ok(Some(aead_encrypt(key, aad, t.as_bytes())?)),
        None => Ok(None),
    }
}

pub(crate) fn open_opt_text(
    key: &[u8; KEY_LEN],
    aad: &[u8],
    blob: Option<Vec<u8>>,
) -> Result<Option<String>> {
    match blob {
        Some(b) => Ok(Some(open_text(key, aad, &b)?)),
        None => Ok(None),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::random_hex;

    #[test]
    fn migrate_applies_reminders_schema_to_v5_and_fresh_databases() {
        let dir = std::env::temp_dir().join(format!("jidar-db-migrate-{}", random_hex(4)));
        std::fs::create_dir_all(&dir).unwrap();
        let key = [7u8; KEY_LEN];
        let conn = create_encrypted(&dir.join("vault.db"), &key).unwrap();
        assert_eq!(migrate(&conn).unwrap(), 6);
        assert_eq!(schema_version(&conn).unwrap(), 6);
        let reminders: i64 = conn
            .query_row("SELECT COUNT(*) FROM reminders", [], |r| r.get(0))
            .unwrap();
        assert_eq!(reminders, 0);

        // A v5 database gains the reminders table when reopened.
        conn.execute_batch(
            "DROP TABLE reminders; DELETE FROM schema_migrations WHERE version = 6;",
        )
        .unwrap();
        assert_eq!(schema_version(&conn).unwrap(), 5);
        assert_eq!(migrate(&conn).unwrap(), 6);
        let tables: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'reminders'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(tables, 1);
    }
}
