//! Self-contained encrypted vault backups (format v2).
//!
//! A backup is one file: an 8-byte magic, a length-prefixed JSON header (vault
//! header with its passphrase and recovery wraps, plus an entry manifest) and the
//! payload (header, `vault.db`, every blob chunk). All of it is created, hashed,
//! verified and restored as a stream, so memory use stays flat regardless of vault
//! size. Entry hashes and a payload MAC are keyed from the vault master key and
//! cover every header field, so a backup can only be verified or restored with the
//! passphrase or the recovery phrase.

use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{BufWriter, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use blake3::Hasher;
use serde::{Deserialize, Serialize};

use crate::crypto::{ct_eq, hkdf_derive, KEY_LEN};
use crate::error::{JidarError, Result};
use crate::header::{
    now_unix, VaultHeader, BLOBS_DIR, DB_FILE, HEADER_FILE, PURPOSE_PASSPHRASE, PURPOSE_RECOVERY,
};
use crate::keys::{unwrap_master_key, MasterKey};
use crate::recovery::RecoveryPhrase;
use crate::vault::Session;

pub const BACKUP_MAGIC: &[u8; 8] = b"JIDBKP02";
pub const BACKUP_FORMAT_VERSION: u16 = 2;

const MAX_BACKUP_HEADER_LEN: usize = 64 * 1024 * 1024;
const MAX_BACKUP_ENTRIES: usize = 200_000;
const MAX_ENTRY_NAME_LEN: usize = 1024;
const COPY_BUFFER: usize = 64 * 1024;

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
    total_payload_len: u64,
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
    file: File,
    payload_start: u64,
    total_bytes: u64,
}

fn mac_key(master: &MasterKey) -> zeroize::Zeroizing<[u8; KEY_LEN]> {
    hkdf_derive(master.as_bytes(), b"jidar/backup-mac/v2")
}

fn entry_key(master: &MasterKey) -> zeroize::Zeroizing<[u8; KEY_LEN]> {
    hkdf_derive(master.as_bytes(), b"jidar/backup-entry/v2")
}

fn push_len_prefixed(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u64).to_be_bytes());
    out.extend_from_slice(bytes);
}

/// Everything in the backup header except the MAC itself.
fn mac_prefix(header: &BackupHeader) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    out.extend_from_slice(b"jidar.backup.header.v2");
    out.extend_from_slice(&header.format_version.to_be_bytes());
    out.extend_from_slice(&header.created_at.to_be_bytes());
    out.extend_from_slice(&header.total_payload_len.to_be_bytes());
    push_len_prefixed(&mut out, header.vault_id.as_bytes());
    let vault_header = serde_json::to_vec(&header.vault_header)
        .map_err(|e| JidarError::Storage(format!("backup header: {e}")))?;
    push_len_prefixed(&mut out, &vault_header);
    let entries = serde_json::to_vec(&header.entries)
        .map_err(|e| JidarError::Storage(format!("backup manifest: {e}")))?;
    push_len_prefixed(&mut out, &entries);
    Ok(out)
}

fn mac_hasher(key: &[u8; KEY_LEN], header: &BackupHeader) -> Result<Hasher> {
    let mut hasher = Hasher::new_keyed(key);
    hasher.update(&mac_prefix(header)?);
    Ok(hasher)
}

fn is_reserved_windows_name(part: &str) -> bool {
    let stem = part.split('.').next().unwrap_or("").to_ascii_uppercase();
    matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL"
            | "COM1" | "COM2" | "COM3" | "COM4" | "COM5" | "COM6" | "COM7" | "COM8" | "COM9"
            | "LPT1" | "LPT2" | "LPT3" | "LPT4" | "LPT5" | "LPT6" | "LPT7" | "LPT8" | "LPT9"
    )
}

fn safe_relative_path(name: &str) -> Result<PathBuf> {
    if name.is_empty()
        || name.len() > MAX_ENTRY_NAME_LEN
        || name.starts_with('/')
        || name.contains('\\')
        || name.contains(':')
        || name.contains('\0')
    {
        return Err(JidarError::Integrity);
    }
    let mut out = PathBuf::new();
    for part in name.split('/') {
        if part.is_empty()
            || part == "."
            || part == ".."
            || part.ends_with('.')
            || part.ends_with(' ')
            || part.chars().any(|c| c.is_control())
            || is_reserved_windows_name(part)
        {
            return Err(JidarError::Integrity);
        }
        out.push(part);
    }
    Ok(out)
}

fn collect_blob_files(dir: &Path, out: &mut Vec<(String, PathBuf)>) -> Result<()> {
    let root = dir.join(BLOBS_DIR);
    let mut stack: Vec<(PathBuf, String)> = vec![(root, BLOBS_DIR.to_string())];
    while let Some((current, prefix)) = stack.pop() {
        if !current.is_dir() {
            continue;
        }
        let mut children: Vec<PathBuf> = fs::read_dir(&current)
            .map_err(|e| crate::error::io_error("cannot read vault directory", &current, &e))?
            .filter_map(|e| e.ok().map(|e| e.path()))
            .collect();
        children.sort();
        for path in children {
            let name = path
                .file_name()
                .and_then(|n| n.to_str())
                .ok_or(JidarError::Integrity)?
                .to_string();
            let rel = format!("{prefix}/{name}");
            if path.is_dir() {
                stack.push((path, rel));
            } else {
                out.push((rel, path));
            }
        }
    }
    Ok(())
}

fn hash_file(path: &Path, key: &[u8; KEY_LEN]) -> Result<(u64, Vec<u8>)> {
    let mut file = File::open(path).map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?;
    let len = file
        .metadata()
        .map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?
        .len();
    let mut hasher = Hasher::new_keyed(key);
    let mut buf = vec![0u8; COPY_BUFFER];
    loop {
        let read = file
            .read(&mut buf)
            .map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?;
        if read == 0 {
            break;
        }
        hasher.update(&buf[..read]);
    }
    Ok((len, hasher.finalize().as_bytes().to_vec()))
}

fn hash_file_into(path: &Path, hasher: &mut Hasher) -> Result<()> {
    let mut file = File::open(path).map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?;
    let mut buf = vec![0u8; COPY_BUFFER];
    loop {
        let read = file
            .read(&mut buf)
            .map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?;
        if read == 0 {
            break;
        }
        hasher.update(&buf[..read]);
    }
    Ok(())
}

impl Session {
    /// Writes a self-contained encrypted backup of this vault to `destination`.
    /// The file is staged next to the destination and renamed into place, so an
    /// interrupted backup never leaves a corrupt file behind.
    pub fn create_backup(&self, destination: &str) -> Result<BackupInfo> {
        let master = self.master()?.clone();
        let header = self.header().clone();
        let dir = self.vault_dir().to_path_buf();

        let header_path = dir.join(HEADER_FILE);
        let db_path = dir.join(DB_FILE);
        if !header_path.is_file() || !db_path.is_file() {
            return Err(JidarError::Integrity);
        }
        let mut files: Vec<(String, PathBuf)> = vec![
            (HEADER_FILE.to_string(), header_path),
            (DB_FILE.to_string(), db_path),
        ];
        collect_blob_files(&dir, &mut files)?;
        if files.len() > MAX_BACKUP_ENTRIES {
            return Err(JidarError::Storage(
                "vault has too many files for a single backup".into(),
            ));
        }

        let hash_key = entry_key(&master);
        let mut entries = Vec::with_capacity(files.len());
        let mut offset: u64 = 0;
        for (name, path) in &files {
            let (len, hash) = hash_file(path, &hash_key)?;
            entries.push(BackupEntry {
                name: name.clone(),
                offset,
                len,
                hash,
            });
            offset = offset.checked_add(len).ok_or(JidarError::Integrity)?;
        }
        let total_payload_len = offset;

        let mut backup_header = BackupHeader {
            format_version: BACKUP_FORMAT_VERSION,
            vault_id: header.vault_id.clone(),
            created_at: now_unix(),
            total_payload_len,
            vault_header: header,
            entries: entries.clone(),
            mac: Vec::new(),
        };
        let mut mac = mac_hasher(&mac_key(&master), &backup_header)?;
        for (_, path) in &files {
            hash_file_into(path, &mut mac)?;
        }
        backup_header.mac = mac.finalize().as_bytes().to_vec();

        let header_json = serde_json::to_vec(&backup_header)
            .map_err(|e| JidarError::Storage(format!("cannot serialize backup header: {e}")))?;
        if header_json.len() > MAX_BACKUP_HEADER_LEN {
            return Err(JidarError::Storage("backup header is too large".into()));
        }

        let dest = Path::new(destination);
        let tmp = crate::fsutil::temp_sibling(dest);
        let write_result = (|| -> Result<u64> {
            let file =
                File::create(&tmp).map_err(|e| crate::error::io_error("cannot write backup", &tmp, &e))?;
            let mut out = BufWriter::new(file);
            let fail = |e: std::io::Error| crate::error::io_error("cannot write backup", &tmp, &e);
            out.write_all(BACKUP_MAGIC).map_err(fail)?;
            out.write_all(&(header_json.len() as u32).to_be_bytes())
                .map_err(fail)?;
            out.write_all(&header_json).map_err(fail)?;
            for (_, path) in &files {
                let mut source = File::open(path)
                    .map_err(|e| crate::error::io_error("cannot read vault file", path, &e))?;
                std::io::copy(&mut source, &mut out).map_err(fail)?;
            }
            out.flush().map_err(fail)?;
            let file = out.into_inner().map_err(|e| fail(e.into_error()))?;
            file.sync_all().map_err(fail)?;
            Ok(12 + header_json.len() as u64 + total_payload_len)
        })();

        let bytes = match write_result {
            Ok(bytes) => bytes,
            Err(e) => {
                let _ = fs::remove_file(&tmp);
                return Err(e);
            }
        };
        if let Err(e) = fs::rename(&tmp, dest) {
            let _ = fs::remove_file(&tmp);
            return Err(crate::error::io_error("cannot write backup", dest, &e));
        }
        Ok(BackupInfo {
            destination: destination.to_string(),
            bytes,
            entry_count: entries.len(),
        })
    }
}

fn parse_backup(path: &str) -> Result<ParsedBackup> {
    let mut file = File::open(path).map_err(|e| match e.kind() {
        std::io::ErrorKind::NotFound => JidarError::NotFound(format!("backup {path}")),
        _ => crate::error::io_error("cannot read backup", Path::new(path), &e),
    })?;
    let total_bytes = file
        .metadata()
        .map_err(|e| crate::error::io_error("cannot read backup", Path::new(path), &e))?
        .len();
    if total_bytes < 12 {
        return Err(JidarError::Integrity);
    }
    let mut head = [0u8; 12];
    file.read_exact(&mut head).map_err(|_| JidarError::Integrity)?;
    if &head[..8] == b"JIDBKP01" {
        return Err(JidarError::Storage(
            "this backup was written by an older pre-release build (format 1) and is not \
             supported; re-create the backup from the vault"
                .into(),
        ));
    }
    if &head[..8] != BACKUP_MAGIC {
        return Err(JidarError::Integrity);
    }
    let header_len = u32::from_be_bytes([head[8], head[9], head[10], head[11]]) as usize;
    if header_len > MAX_BACKUP_HEADER_LEN {
        return Err(JidarError::Integrity);
    }
    let header_end = 12u64
        .checked_add(header_len as u64)
        .ok_or(JidarError::Integrity)?;
    if header_end > total_bytes {
        return Err(JidarError::Integrity);
    }
    let mut header_bytes = vec![0u8; header_len];
    file.read_exact(&mut header_bytes)
        .map_err(|_| JidarError::Integrity)?;
    let header: BackupHeader =
        serde_json::from_slice(&header_bytes).map_err(|_| JidarError::Integrity)?;
    if header.format_version != BACKUP_FORMAT_VERSION {
        // Backups written by pre-release builds used format 1 and are not read.
        return Err(JidarError::Storage(format!(
            "backup format {} is not supported (this build reads format {}); \
             re-create the backup from the vault it was made from",
            header.format_version, BACKUP_FORMAT_VERSION
        )));
    }
    if header.entries.len() > MAX_BACKUP_ENTRIES {
        return Err(JidarError::Integrity);
    }
    let payload_len = total_bytes - header_end;
    if payload_len != header.total_payload_len {
        return Err(JidarError::Integrity);
    }
    let mut cursor: u64 = 0;
    let mut names: HashSet<&str> = HashSet::new();
    for entry in &header.entries {
        safe_relative_path(&entry.name)?;
        if !names.insert(entry.name.as_str()) {
            return Err(JidarError::Integrity);
        }
        if entry.offset != cursor || entry.hash.len() != 32 {
            return Err(JidarError::Integrity);
        }
        cursor = cursor
            .checked_add(entry.len)
            .ok_or(JidarError::Integrity)?;
        if cursor > payload_len {
            return Err(JidarError::Integrity);
        }
    }
    if cursor != payload_len || !names.contains(HEADER_FILE) || !names.contains(DB_FILE) {
        return Err(JidarError::Integrity);
    }
    Ok(ParsedBackup {
        header,
        file,
        payload_start: header_end,
        total_bytes,
    })
}

fn verify_with_master(parsed: &mut ParsedBackup, master: &MasterKey) -> Result<BackupSummary> {
    let hash_key = entry_key(master);
    let mut mac = mac_hasher(&mac_key(master), &parsed.header)?;
    let mut buf = vec![0u8; COPY_BUFFER];
    parsed
        .file
        .seek(SeekFrom::Start(parsed.payload_start))
        .map_err(|_| JidarError::Integrity)?;
    for entry in &parsed.header.entries {
        let mut hasher = Hasher::new_keyed(&hash_key);
        let mut remaining = entry.len;
        while remaining > 0 {
            let want = remaining.min(COPY_BUFFER as u64) as usize;
            parsed
                .file
                .read_exact(&mut buf[..want])
                .map_err(|_| JidarError::Integrity)?;
            hasher.update(&buf[..want]);
            mac.update(&buf[..want]);
            remaining -= want as u64;
        }
        if !ct_eq(hasher.finalize().as_bytes(), &entry.hash) {
            return Err(JidarError::Integrity);
        }
    }
    if !ct_eq(mac.finalize().as_bytes(), &parsed.header.mac) {
        return Err(JidarError::Integrity);
    }
    Ok(BackupSummary {
        vault_id: parsed.header.vault_id.clone(),
        created_at: parsed.header.created_at,
        entry_count: parsed.header.entries.len(),
        payload_bytes: parsed.header.total_payload_len,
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
    let normalized = RecoveryPhrase::normalize(phrase);
    let header = &parsed.header.vault_header;
    let kek = header.recovery.kdf.derive_kek(&normalized)?;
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
    let mut parsed = parse_backup(path)?;
    let master = master_from_backup(&parsed, passphrase)?;
    verify_with_master(&mut parsed, &master)
}

/// Verifies a backup using the 24-word recovery phrase.
pub fn verify_backup_with_recovery(path: &str, phrase: &str) -> Result<BackupSummary> {
    let mut parsed = parse_backup(path)?;
    let master = master_from_backup_recovery(&parsed, phrase)?;
    verify_with_master(&mut parsed, &master)
}

fn restore_parsed(
    parsed: &mut ParsedBackup,
    destination: &str,
    master: &MasterKey,
) -> Result<BackupSummary> {
    let summary = verify_with_master(parsed, master)?;
    let dest = Path::new(destination);
    if dest.join(HEADER_FILE).exists() {
        return Err(JidarError::VaultExists(destination.to_string()));
    }
    if dest.exists() {
        let empty_dir = dest.is_dir()
            && fs::read_dir(dest)
                .map(|mut entries| entries.next().is_none())
                .unwrap_or(false);
        if !empty_dir {
            return Err(JidarError::Storage(format!(
                "restore destination {} already exists and is not empty",
                dest.display()
            )));
        }
        fs::remove_dir(dest).map_err(|e| {
            crate::error::io_error("cannot prepare restore destination", dest, &e)
        })?;
    }

    // Stage the whole tree next to the destination, writing the header last, and
    // rename it into place so a failed restore never leaves a half-written vault.
    let staging = crate::fsutil::temp_sibling(dest);
    let result = (|| -> Result<()> {
        fs::create_dir_all(&staging).map_err(|e| {
            crate::error::io_error("cannot create restore directory", &staging, &e)
        })?;
        let mut ordered: Vec<&BackupEntry> = parsed
            .header
            .entries
            .iter()
            .filter(|e| e.name != HEADER_FILE)
            .collect();
        ordered.extend(parsed.header.entries.iter().filter(|e| e.name == HEADER_FILE));
        let mut buf = vec![0u8; COPY_BUFFER];
        for entry in ordered {
            let rel = safe_relative_path(&entry.name)?;
            let target = staging.join(&rel);
            if let Some(parent) = target.parent() {
                fs::create_dir_all(parent).map_err(|e| {
                    crate::error::io_error("cannot create restore directory", parent, &e)
                })?;
            }
            let position = parsed
                .payload_start
                .checked_add(entry.offset)
                .ok_or(JidarError::Integrity)?;
            parsed
                .file
                .seek(SeekFrom::Start(position))
                .map_err(|_| JidarError::Integrity)?;
            let file = File::create(&target).map_err(|e| {
                crate::error::io_error("cannot write restored file", &target, &e)
            })?;
            let mut writer = BufWriter::new(file);
            let mut remaining = entry.len;
            while remaining > 0 {
                let want = remaining.min(COPY_BUFFER as u64) as usize;
                parsed
                    .file
                    .read_exact(&mut buf[..want])
                    .map_err(|_| JidarError::Integrity)?;
                writer.write_all(&buf[..want]).map_err(|e| {
                    crate::error::io_error("cannot write restored file", &target, &e)
                })?;
                remaining -= want as u64;
            }
            writer.flush().map_err(|e| {
                crate::error::io_error("cannot write restored file", &target, &e)
            })?;
            let file = writer.into_inner().map_err(|e| {
                crate::error::io_error("cannot write restored file", &target, &e.into_error())
            })?;
            file.sync_all().map_err(|e| {
                crate::error::io_error("cannot write restored file", &target, &e)
            })?;
        }
        Ok(())
    })();
    if let Err(err) = result {
        let _ = fs::remove_dir_all(&staging);
        return Err(err);
    }
    if let Err(e) = fs::rename(&staging, dest) {
        let _ = fs::remove_dir_all(&staging);
        return Err(crate::error::io_error("cannot finish restore", dest, &e));
    }
    Ok(summary)
}

/// Restores a backup into a new vault directory. Fails closed if the passphrase
/// is wrong or any hash does not match, before writing anything.
pub fn restore_backup(path: &str, destination: &str, passphrase: &str) -> Result<BackupSummary> {
    let mut parsed = parse_backup(path)?;
    let master = master_from_backup(&parsed, passphrase)?;
    restore_parsed(&mut parsed, destination, &master)
}

/// Restores a backup using the 24-word recovery phrase.
pub fn restore_backup_with_recovery(
    path: &str,
    destination: &str,
    phrase: &str,
) -> Result<BackupSummary> {
    let mut parsed = parse_backup(path)?;
    let master = master_from_backup_recovery(&parsed, phrase)?;
    restore_parsed(&mut parsed, destination, &master)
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
        let (vault, phrase) = Vault::create(&vault_dir, "backup-pass-1", Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock("backup-pass-1").unwrap();
        let collection = session.create_collection("Learning", "book", "#3F6B5C", 0).unwrap();
        let data = b"backup payload data".to_vec();
        let file = session.import_file(&collection.id, "note.txt", Some("text/plain"), &data).unwrap();
        let note = session.create_note(&collection.id, "T1", "B1").unwrap();

        let backup_path = dir.join("vault.jbkp");
        let info = session.create_backup(backup_path.to_str().unwrap()).unwrap();
        assert!(info.entry_count >= 3);
        assert!(backup_path.exists());

        let summary = verify_backup(backup_path.to_str().unwrap(), "backup-pass-1").unwrap();
        assert_eq!(summary.entry_count, info.entry_count);
        drop(session);

        let restored_dir = dir.join("restored");
        restore_backup(backup_path.to_str().unwrap(), restored_dir.to_str().unwrap(), "backup-pass-1").unwrap();

        let restored = Vault::new(&restored_dir);
        let session = restored.unlock("backup-pass-1").unwrap();
        assert_eq!(session.list_collections().unwrap()[0].name, "Learning");
        assert_eq!(session.read_file(&file.id).unwrap().as_slice(), data.as_slice());
        assert_eq!(session.get_note(&note.id).unwrap().body, "B1");
        assert!(restored.unlock_with_recovery(phrase.as_str()).is_ok());
    }

    #[test]
    fn wrong_passphrase_and_tampering_fail_closed() {
        let dir = temp_dir("tamper");
        let vault_dir = dir.join("vault");
        let (vault, phrase) = Vault::create(&vault_dir, "backup-pass-2", Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock("backup-pass-2").unwrap();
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
            verify_backup(tampered.to_str().unwrap(), "backup-pass-2"),
            Err(JidarError::Integrity)
        ));

        // Truncated file fails to parse.
        let truncated = dir.join("truncated.jbkp");
        let short = &bytes[..bytes.len() / 2];
        fs::write(&truncated, short).unwrap();
        assert!(verify_backup(truncated.to_str().unwrap(), "backup-pass-2").is_err());
    }
}
