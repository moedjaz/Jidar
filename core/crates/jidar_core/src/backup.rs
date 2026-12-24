//! Self-contained encrypted vault backups.
//!
//! A backup is one file: an 8-byte magic, a length-prefixed JSON header
//! (vault header with its passphrase and recovery wraps, plus an entry manifest),
//! and the payload (header, `vault.db`, and every blob chunk). Entry hashes and a
//! payload MAC are keyed from the vault master key, so a backup can only be
//! verified or restored with the passphrase or the recovery phrase.

use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::crypto::{blake3_keyed, hkdf_derive, KEY_LEN};
use crate::error::{JidarError, Result};
use crate::header::{
    now_unix, VaultHeader, BLOBS_DIR, DB_FILE, HEADER_FILE, PURPOSE_PASSPHRASE, PURPOSE_RECOVERY,
};
use crate::keys::{unwrap_master_key, MasterKey};
use crate::recovery::RecoveryPhrase;
use crate::vault::Session;

pub const BACKUP_MAGIC: &[u8; 8] = b"JIDBKP01";
pub const BACKUP_FORMAT_VERSION: u16 = 1;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct BackupEntry {
    pub name: String,
    pub offset: u64,
    pub len: u64,
    pub hash: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
struct BackupHeader {
    format_version: u16,
    vault_id: String,
    created_at: u64,
    vault_header: VaultHeader,
    entries: Vec<BackupEntry>,
    mac: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackupInfo {
    pub destination: String,
    pub bytes: u64,
    pub entry_count: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackupSummary {
    pub vault_id: String,
    pub created_at: u64,
    pub entry_count: usize,
    pub payload_bytes: u64,
    pub backup_bytes: u64,
}

struct ParsedBackup {
    header: BackupHeader,
    payload: Vec<u8>,
    total_bytes: u64,
}

fn mac_key(master: &MasterKey) -> zeroize::Zeroizing<[u8; KEY_LEN]> {
    hkdf_derive(master.as_bytes(), b"jidar/backup-mac/v1")
}

fn entry_key(master: &MasterKey) -> zeroize::Zeroizing<[u8; KEY_LEN]> {
    hkdf_derive(master.as_bytes(), b"jidar/backup-entry/v1")
}

fn entries_canonical(entries: &[BackupEntry]) -> Result<Vec<u8>> {
    serde_json::to_vec(entries).map_err(|e| JidarError::Storage(format!("backup manifest: {e}")))
}

fn mac_input(entries: &[BackupEntry], payload: &[u8]) -> Result<Vec<u8>> {
    let mut input = entries_canonical(entries)?;
    input.extend_from_slice(payload);
    Ok(input)
}

fn safe_relative_path(name: &str) -> Result<PathBuf> {
    if name.is_empty() || name.starts_with('/') || name.contains('\\') || name.contains(':') {
        return Err(JidarError::Integrity);
    }
    let mut out = PathBuf::new();
    for part in name.split('/') {
        if part.is_empty() || part == "." || part == ".." {
            return Err(JidarError::Integrity);
        }
        out.push(part);
    }
    Ok(out)
}

fn collect_dir(root: &Path, current: &Path, prefix: &str, out: &mut Vec<(String, Vec<u8>)>) -> Result<()> {
    let mut children: Vec<PathBuf> = fs::read_dir(current)
        .map_err(|e| JidarError::Storage(format!("cannot read {}: {e}", current.display())))?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .collect();
    children.sort();
    for path in children {
        let name = path
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or(JidarError::Integrity)?
            .to_string();
        let rel = if prefix.is_empty() {
            name
        } else {
            format!("{prefix}/{name}")
        };
        if path.is_dir() {
            collect_dir(root, &path, &rel, out)?;
        } else {
            let bytes = fs::read(&path)
                .map_err(|e| JidarError::Storage(format!("cannot read {}: {e}", path.display())))?;
            out.push((rel, bytes));
        }
    }
    Ok(())
}

impl Session {
    /// Writes a self-contained encrypted backup of this vault to `destination`.
    pub fn create_backup(&self, destination: &str) -> Result<BackupInfo> {
        let master = self.master()?;
        let header = self.header();
        let dir = self.vault_dir();

        let mut files: Vec<(String, Vec<u8>)> = Vec::new();
        let header_bytes = fs::read(dir.join(HEADER_FILE))
            .map_err(|e| JidarError::Storage(format!("cannot read vault header: {e}")))?;
        files.push((HEADER_FILE.to_string(), header_bytes));
        let db_bytes = fs::read(dir.join(DB_FILE))
            .map_err(|e| JidarError::Storage(format!("cannot read vault database: {e}")))?;
        files.push((DB_FILE.to_string(), db_bytes));
        let blobs_dir = dir.join(BLOBS_DIR);
        if blobs_dir.is_dir() {
            collect_dir(&blobs_dir, &blobs_dir, BLOBS_DIR, &mut files)?;
        }

        let hash_key = entry_key(master);
        let mut payload: Vec<u8> = Vec::new();
        let mut entries: Vec<BackupEntry> = Vec::with_capacity(files.len());
        for (name, bytes) in &files {
            let offset = payload.len() as u64;
            let hash = blake3_keyed(&hash_key, bytes).to_vec();
            payload.extend_from_slice(bytes);
            entries.push(BackupEntry {
                name: name.clone(),
                offset,
                len: bytes.len() as u64,
                hash,
            });
        }

        let mac = blake3_keyed(&mac_key(master), &mac_input(&entries, &payload)?).to_vec();
        let backup_header = BackupHeader {
            format_version: BACKUP_FORMAT_VERSION,
            vault_id: header.vault_id.clone(),
            created_at: now_unix(),
            vault_header: header.clone(),
            entries: entries.clone(),
            mac,
        };
        let header_json = serde_json::to_vec(&backup_header)
            .map_err(|e| JidarError::Storage(format!("cannot serialize backup header: {e}")))?;

        let mut out = Vec::with_capacity(BACKUP_MAGIC.len() + 4 + header_json.len() + payload.len());
        out.extend_from_slice(BACKUP_MAGIC);
        out.extend_from_slice(&(header_json.len() as u32).to_be_bytes());
        out.extend_from_slice(&header_json);
        out.extend_from_slice(&payload);

        fs::write(destination, &out)
            .map_err(|e| JidarError::Storage(format!("cannot write backup: {e}")))?;

        Ok(BackupInfo {
            destination: destination.to_string(),
            bytes: out.len() as u64,
            entry_count: entries.len(),
        })
    }
}

fn parse_backup(path: &str) -> Result<ParsedBackup> {
    let bytes = fs::read(path).map_err(|_| JidarError::NotFound(format!("backup {path}")))?;
    let total_bytes = bytes.len() as u64;
    if bytes.len() < BACKUP_MAGIC.len() + 4 || &bytes[..BACKUP_MAGIC.len()] != BACKUP_MAGIC {
        return Err(JidarError::Integrity);
    }
    let len_start = BACKUP_MAGIC.len();
    let mut len_buf = [0u8; 4];
    len_buf.copy_from_slice(&bytes[len_start..len_start + 4]);
    let header_len = u32::from_be_bytes(len_buf) as usize;
    let header_start = len_start + 4;
    if bytes.len() < header_start + header_len {
        return Err(JidarError::Integrity);
    }
    let header: BackupHeader = serde_json::from_slice(&bytes[header_start..header_start + header_len])
        .map_err(|_| JidarError::Integrity)?;
    if header.format_version != BACKUP_FORMAT_VERSION {
        return Err(JidarError::UnsupportedVersion(header.format_version));
    }
    let payload = bytes[header_start + header_len..].to_vec();
    Ok(ParsedBackup {
        header,
        payload,
        total_bytes,
    })
}

fn verify_with_master(parsed: &ParsedBackup, master: &MasterKey) -> Result<BackupSummary> {
    let hash_key = entry_key(master);
    for entry in &parsed.header.entries {
        let end = entry
            .offset
            .checked_add(entry.len)
            .ok_or(JidarError::Integrity)?;
        if end > parsed.payload.len() as u64 {
            return Err(JidarError::Integrity);
        }
        let slice = &parsed.payload[entry.offset as usize..end as usize];
        if blake3_keyed(&hash_key, slice) != entry.hash.as_slice() {
            return Err(JidarError::Integrity);
        }
        let _ = safe_relative_path(&entry.name)?;
    }
    let expected = blake3_keyed(&mac_key(master), &mac_input(&parsed.header.entries, &parsed.payload)?);
    if expected != parsed.header.mac.as_slice() {
        return Err(JidarError::Integrity);
    }
    Ok(BackupSummary {
        vault_id: parsed.header.vault_id.clone(),
        created_at: parsed.header.created_at,
        entry_count: parsed.header.entries.len(),
        payload_bytes: parsed.payload.len() as u64,
        backup_bytes: parsed.total_bytes,
    })
}

fn master_from_backup(parsed: &ParsedBackup, passphrase: &str) -> Result<MasterKey> {
    let header = &parsed.header.vault_header;
    let kek = header.passphrase.kdf.derive_kek(passphrase)?;
    unwrap_master_key(
        &kek,
        &header.vault_id,
        PURPOSE_PASSPHRASE,
        &header.passphrase.ciphertext,
    )
}

fn master_from_backup_recovery(parsed: &ParsedBackup, phrase: &str) -> Result<MasterKey> {
    let _ = RecoveryPhrase::validate(phrase)?;
    let header = &parsed.header.vault_header;
    let kek = header.recovery.kdf.derive_kek(phrase)?;
    unwrap_master_key(
        &kek,
        &header.vault_id,
        PURPOSE_RECOVERY,
        &header.recovery.ciphertext,
    )
    .map_err(|_| JidarError::InvalidRecoveryPhrase)
}

/// Verifies every entry hash and the payload MAC without touching the disk.
/// The passphrase is the vault passphrase the backup was made with.
pub fn verify_backup(path: &str, passphrase: &str) -> Result<BackupSummary> {
    let parsed = parse_backup(path)?;
    let master = master_from_backup(&parsed, passphrase)?;
    verify_with_master(&parsed, &master)
}

/// Verifies a backup using the 24-word recovery phrase.
pub fn verify_backup_with_recovery(path: &str, phrase: &str) -> Result<BackupSummary> {
    let parsed = parse_backup(path)?;
    let master = master_from_backup_recovery(&parsed, phrase)?;
    verify_with_master(&parsed, &master)
}

fn restore_parsed(parsed: &ParsedBackup, destination: &str, master: &MasterKey) -> Result<BackupSummary> {
    let summary = verify_with_master(parsed, master)?;
    let dest = Path::new(destination);
    if dest.join(HEADER_FILE).exists() {
        return Err(JidarError::VaultExists(destination.to_string()));
    }
    fs::create_dir_all(dest)
        .map_err(|e| JidarError::Storage(format!("cannot create restore directory: {e}")))?;
    for entry in &parsed.header.entries {
        let rel = safe_relative_path(&entry.name)?;
        let target = dest.join(rel);
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| JidarError::Storage(format!("cannot create directory: {e}")))?;
        }
        let slice = &parsed.payload[entry.offset as usize..(entry.offset + entry.len) as usize];
        fs::write(&target, slice)
            .map_err(|e| JidarError::Storage(format!("cannot restore {}: {e}", entry.name)))?;
    }
    Ok(summary)
}

/// Restores a backup into a new vault directory. Fails closed if the passphrase
/// is wrong or any hash does not match, before writing anything.
pub fn restore_backup(path: &str, destination: &str, passphrase: &str) -> Result<BackupSummary> {
    let parsed = parse_backup(path)?;
    let master = master_from_backup(&parsed, passphrase)?;
    restore_parsed(&parsed, destination, &master)
}

/// Restores a backup using the 24-word recovery phrase.
pub fn restore_backup_with_recovery(
    path: &str,
    destination: &str,
    phrase: &str,
) -> Result<BackupSummary> {
    let parsed = parse_backup(path)?;
    let master = master_from_backup_recovery(&parsed, phrase)?;
    restore_parsed(&parsed, destination, &master)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::KdfParams;
    use crate::vault::Vault;

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "jidar-backup-tests-{name}-{}",
            crate::crypto::random_hex(4)
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn round_trip_restore_on_fresh_vault() {
        let dir = temp_dir("roundtrip");
        let vault_dir = dir.join("vault");
        let (vault, phrase) = Vault::create(&vault_dir, "backup-pass", Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock("backup-pass").unwrap();
        let collection = session.create_collection("Learning", "book", "#3F6B5C", 0).unwrap();
        let data = b"backup payload data".to_vec();
        let file = session.import_file(&collection.id, "note.txt", Some("text/plain"), &data).unwrap();
        let note = session.create_note(&collection.id, "T1", "B1").unwrap();

        let backup_path = dir.join("vault.jbkp");
        let info = session.create_backup(backup_path.to_str().unwrap()).unwrap();
        assert!(info.entry_count >= 3);
        assert!(backup_path.exists());

        let summary = verify_backup(backup_path.to_str().unwrap(), "backup-pass").unwrap();
        assert_eq!(summary.entry_count, info.entry_count);
        drop(session);

        let restored_dir = dir.join("restored");
        restore_backup(backup_path.to_str().unwrap(), restored_dir.to_str().unwrap(), "backup-pass").unwrap();

        let restored = Vault::new(&restored_dir);
        let session = restored.unlock("backup-pass").unwrap();
        assert_eq!(session.list_collections().unwrap()[0].name, "Learning");
        assert_eq!(session.read_file(&file.id).unwrap().as_slice(), data.as_slice());
        assert_eq!(session.get_note(&note.id).unwrap().body, "B1");
        assert!(restored.unlock_with_recovery(phrase.as_str()).is_ok());
    }

    #[test]
    fn wrong_passphrase_and_tampering_fail_closed() {
        let dir = temp_dir("tamper");
        let vault_dir = dir.join("vault");
        let (vault, phrase) = Vault::create(&vault_dir, "backup-pass", Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock("backup-pass").unwrap();
        let collection = session.create_collection("Work", "briefcase", "#111111", 0).unwrap();
        session
            .import_file(&collection.id, "a.bin", Some("application/octet-stream"), b"secret bytes")
            .unwrap();
        let backup_path = dir.join("v.jbkp");
        session.create_backup(backup_path.to_str().unwrap()).unwrap();
        let path = backup_path.to_str().unwrap();

        // Wrong passphrase cannot verify or restore.
        assert!(matches!(verify_backup(path, "nope"), Err(JidarError::InvalidCredentials)));
        assert!(restore_backup(path, dir.join("r1").to_str().unwrap(), "nope").is_err());
        assert!(!dir.join("r1").exists());

        // Wrong recovery phrase cannot verify.
        let other = RecoveryPhrase::generate().unwrap();
        assert!(verify_backup_with_recovery(path, other.as_str()).is_err());

        // The recovery phrase verifies and restores.
        verify_backup_with_recovery(path, phrase.as_str()).unwrap();
        restore_backup_with_recovery(path, dir.join("r2").to_str().unwrap(), phrase.as_str()).unwrap();

        // Tampered payload byte fails verification.
        let mut bytes = fs::read(&backup_path).unwrap();
        let last = bytes.len() - 3;
        bytes[last] ^= 0x01;
        let tampered = dir.join("tampered.jbkp");
        fs::write(&tampered, &bytes).unwrap();
        assert!(matches!(
            verify_backup(tampered.to_str().unwrap(), "backup-pass"),
            Err(JidarError::Integrity)
        ));

        // Truncated file fails to parse.
        let truncated = dir.join("truncated.jbkp");
        let short = &bytes[..bytes.len() / 2];
        fs::write(&truncated, short).unwrap();
        assert!(verify_backup(truncated.to_str().unwrap(), "backup-pass").is_err());
    }
}
