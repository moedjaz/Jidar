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

use crate::crypto::{ct_eq, hkdf_derive, random_hex, KEY_LEN};
use crate::error::{io_error, JidarError, Result};
use crate::header::{
    now_unix, VaultHeader, BLOBS_DIR, DB_FILE, HEADER_FILE, PURPOSE_PASSPHRASE, PURPOSE_RECOVERY,
};
use crate::keys::{unwrap_master_key, MasterKey};
use crate::recovery::RecoveryPhrase;
use crate::vault::{Session, Vault};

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

#[derive(Clone, Copy)]
enum RestoreSecret<'a> {
    Passphrase(&'a str),
    RecoveryPhrase(&'a str),
}

/// Result of replacing the active vault with a verified backup in place.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InPlaceRestoreResult {
    pub summary: BackupSummary,
    pub safety_copy: PathBuf,
}

#[derive(Serialize, Deserialize)]
struct RestoreJournal {
    vault: PathBuf,
    displaced: PathBuf,
    staging: PathBuf,
    safety_copy: PathBuf,
}

fn sibling_of(path: &Path, file_name: String) -> PathBuf {
    match path.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent.join(file_name),
        _ => PathBuf::from(file_name),
    }
}

fn restore_journal_path(vault_dir: &Path) -> PathBuf {
    let name = vault_dir
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("vault");
    sibling_of(vault_dir, format!(".{name}.restore-journal"))
}

fn paths_match(a: &Path, b: &Path) -> bool {
    if a == b {
        return true;
    }
    match (fs::canonicalize(a), fs::canonicalize(b)) {
        (Ok(x), Ok(y)) => x == y,
        _ => false,
    }
}

fn files_equal(a: &Path, b: &Path) -> Result<bool> {
    let mut fa = File::open(a).map_err(|e| io_error("cannot verify safety copy", a, &e))?;
    let mut fb = File::open(b).map_err(|e| io_error("cannot verify safety copy", b, &e))?;
    let mut bufa = vec![0u8; COPY_BUFFER];
    let mut bufb = vec![0u8; COPY_BUFFER];
    loop {
        let ra = fa
            .read(&mut bufa)
            .map_err(|e| io_error("cannot verify safety copy", a, &e))?;
        let rb = fb
            .read(&mut bufb)
            .map_err(|e| io_error("cannot verify safety copy", b, &e))?;
        if ra != rb || bufa[..ra] != bufb[..rb] {
            return Ok(false);
        }
        if ra == 0 {
            return Ok(true);
        }
    }
}

fn collect_tree(root: &Path) -> Result<Vec<(String, bool, u64)>> {
    let mut out = Vec::new();
    let mut stack = vec![(root.to_path_buf(), String::new())];
    while let Some((current, prefix)) = stack.pop() {
        let mut children: Vec<PathBuf> = fs::read_dir(&current)
            .map_err(|e| io_error("cannot read vault directory", &current, &e))?
            .filter_map(|entry| entry.ok().map(|entry| entry.path()))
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
            let meta = fs::symlink_metadata(&path)
                .map_err(|e| io_error("cannot read vault directory", &path, &e))?;
            if meta.file_type().is_symlink() {
                return Err(JidarError::Integrity);
            }
            if meta.is_dir() {
                out.push((rel.clone(), true, 0));
                stack.push((path, rel));
            } else if meta.is_file() {
                out.push((rel, false, meta.len()));
            } else {
                return Err(JidarError::Integrity);
            }
        }
    }
    out.sort();
    Ok(out)
}

fn copy_dir_verified(src: &Path, dst: &Path) -> Result<()> {
    if dst.exists() {
        return Err(JidarError::Storage(format!(
            "safety copy destination {} already exists",
            dst.display()
        )));
    }
    let result = (|| -> Result<()> {
        fs::create_dir_all(dst).map_err(|e| io_error("cannot create safety copy", dst, &e))?;
        let mut stack = vec![(src.to_path_buf(), dst.to_path_buf())];
        while let Some((from_dir, to_dir)) = stack.pop() {
            let mut children: Vec<PathBuf> = fs::read_dir(&from_dir)
                .map_err(|e| io_error("cannot read vault directory", &from_dir, &e))?
                .filter_map(|entry| entry.ok().map(|entry| entry.path()))
                .collect();
            children.sort();
            for from in children {
                let name = from.file_name().ok_or(JidarError::Integrity)?;
                let to = to_dir.join(name);
                let meta = fs::symlink_metadata(&from)
                    .map_err(|e| io_error("cannot read vault directory", &from, &e))?;
                if meta.file_type().is_symlink() {
                    return Err(JidarError::Integrity);
                }
                if meta.is_dir() {
                    fs::create_dir_all(&to)
                        .map_err(|e| io_error("cannot copy vault directory", &to, &e))?;
                    stack.push((from, to));
                } else if meta.is_file() {
                    fs::copy(&from, &to)
                        .map_err(|e| io_error("cannot copy vault file", &to, &e))?;
                } else {
                    return Err(JidarError::Integrity);
                }
            }
        }
        let src_tree = collect_tree(src)?;
        let dst_tree = collect_tree(dst)?;
        if src_tree != dst_tree {
            return Err(JidarError::Integrity);
        }
        for (rel, is_dir, _) in &src_tree {
            if !is_dir {
                let from = src.join(rel);
                let to = dst.join(rel);
                if !files_equal(&from, &to)? {
                    return Err(JidarError::Integrity);
                }
            }
        }
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(dst);
    }
    result
}

fn confirm_staged_file(staging: &Path, entry: &BackupEntry, key: &[u8; KEY_LEN]) -> Result<()> {
    let rel = safe_relative_path(&entry.name)?;
    let path = staging.join(&rel);
    let meta = fs::symlink_metadata(&path).map_err(|_| JidarError::Integrity)?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return Err(JidarError::Integrity);
    }
    let (len, hash) = hash_file(&path, key)?;
    if len != entry.len || !ct_eq(&hash, &entry.hash) {
        return Err(JidarError::Integrity);
    }
    Ok(())
}

/// A verified backup staged next to the active vault, with a verified encrypted
/// safety copy of the active vault already on disk. Nothing has been swapped yet.
pub struct PreparedInPlaceRestore {
    vault_dir: PathBuf,
    staging: PathBuf,
    displaced: PathBuf,
    safety_copy: PathBuf,
    journal: PathBuf,
    summary: BackupSummary,
    finished: bool,
}

impl PreparedInPlaceRestore {
    pub fn safety_copy(&self) -> &Path {
        &self.safety_copy
    }

    pub fn summary(&self) -> &BackupSummary {
        &self.summary
    }
}

impl Drop for PreparedInPlaceRestore {
    fn drop(&mut self) {
        if !self.finished {
            let _ = fs::remove_dir_all(&self.staging);
        }
    }
}

fn prepare_verified_restore(
    vault_dir: &Path,
    parsed: &mut ParsedBackup,
    master: &MasterKey,
    secret: RestoreSecret<'_>,
    summary: BackupSummary,
) -> Result<PreparedInPlaceRestore> {
    recover_interrupted_restore(vault_dir)?;
    if !vault_dir.is_dir() || !vault_dir.join(HEADER_FILE).is_file() {
        return Err(JidarError::VaultNotFound(vault_dir.display().to_string()));
    }

    let name = vault_dir
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("vault");
    let mut safety_copy;
    loop {
        safety_copy = sibling_of(
            vault_dir,
            format!(
                "{name}.pre-restore-{}-{}",
                now_unix(),
                random_hex(4)
            ),
        );
        if !safety_copy.exists() {
            break;
        }
    }
    copy_dir_verified(vault_dir, &safety_copy)?;

    let staging = crate::fsutil::temp_sibling(vault_dir);
    let staging_str = staging
        .to_str()
        .ok_or_else(|| JidarError::Storage("staging path is not valid UTF-8".into()))?
        .to_string();
    if let Err(err) = restore_parsed(parsed, &staging_str, master) {
        let _ = fs::remove_dir_all(&staging);
        return Err(err);
    }

    let verify_result = (|| -> Result<()> {
        let key = entry_key(master);
        for entry in &parsed.header.entries {
            confirm_staged_file(&staging, entry, &key)?;
        }
        let staged_vault = Vault::new(&staging);
        let header = staged_vault.header()?;
        if header.vault_id != parsed.header.vault_id {
            return Err(JidarError::Integrity);
        }
        match secret {
            RestoreSecret::Passphrase(passphrase) => {
                drop(staged_vault.unlock(passphrase)?);
            }
            RestoreSecret::RecoveryPhrase(phrase) => {
                drop(staged_vault.unlock_with_recovery(phrase)?);
            }
        }
        Ok(())
    })();
    if let Err(err) = verify_result {
        let _ = fs::remove_dir_all(&staging);
        return Err(err);
    }

    let displaced = crate::fsutil::temp_sibling(vault_dir);
    let journal = restore_journal_path(vault_dir);
    Ok(PreparedInPlaceRestore {
        vault_dir: vault_dir.to_path_buf(),
        staging,
        displaced,
        safety_copy,
        journal,
        summary,
        finished: false,
    })
}

fn prepare_passphrase_restore(
    vault_dir: &Path,
    backup_path: &str,
    passphrase: &str,
) -> Result<PreparedInPlaceRestore> {
    let mut parsed = parse_backup(backup_path)?;
    let master = master_from_backup(&parsed, passphrase)?;
    let summary = verify_with_master(&mut parsed, &master)?;
    prepare_verified_restore(
        vault_dir,
        &mut parsed,
        &master,
        RestoreSecret::Passphrase(passphrase),
        summary,
    )
}

fn prepare_recovery_restore(
    vault_dir: &Path,
    backup_path: &str,
    phrase: &str,
) -> Result<PreparedInPlaceRestore> {
    let mut parsed = parse_backup(backup_path)?;
    let master = master_from_backup_recovery(&parsed, phrase)?;
    let summary = verify_with_master(&mut parsed, &master)?;
    prepare_verified_restore(
        vault_dir,
        &mut parsed,
        &master,
        RestoreSecret::RecoveryPhrase(phrase),
        summary,
    )
}

fn rollback_vault_dir(vault_dir: &Path, displaced: &Path, safety_copy: &Path) -> bool {
    if vault_dir.join(HEADER_FILE).is_file() {
        return true;
    }
    if vault_dir.exists() {
        let _ = fs::remove_dir_all(vault_dir);
    }
    if displaced.is_dir() && fs::rename(displaced, vault_dir).is_ok() {
        return true;
    }
    if safety_copy.join(HEADER_FILE).is_file() && copy_dir_verified(safety_copy, vault_dir).is_ok() {
        return true;
    }
    false
}

fn commit_prepared_restore(
    prepared: &mut PreparedInPlaceRestore,
    after_move_aside: impl FnOnce() -> Result<()>,
) -> Result<InPlaceRestoreResult> {
    let journal = RestoreJournal {
        vault: prepared.vault_dir.clone(),
        displaced: prepared.displaced.clone(),
        staging: prepared.staging.clone(),
        safety_copy: prepared.safety_copy.clone(),
    };
    let journal_bytes =
        serde_json::to_vec(&journal).map_err(|e| JidarError::Storage(format!("restore journal: {e}")))?;
    crate::fsutil::write_atomic(&prepared.journal, &journal_bytes, "cannot write restore journal")?;

    if let Err(e) = fs::rename(&prepared.vault_dir, &prepared.displaced) {
        let _ = fs::remove_file(&prepared.journal);
        prepared.finished = true;
        return Err(io_error(
            "cannot move the current vault aside",
            &prepared.vault_dir,
            &e,
        ));
    }

    let swap = (|| -> Result<()> {
        after_move_aside()?;
        fs::rename(&prepared.staging, &prepared.vault_dir)
            .map_err(|e| io_error("cannot install the restored vault", &prepared.vault_dir, &e))
    })();
    if let Err(err) = swap {
        let rolled_back = rollback_vault_dir(
            &prepared.vault_dir,
            &prepared.displaced,
            &prepared.safety_copy,
        );
        if rolled_back {
            let _ = fs::remove_file(&prepared.journal);
            if prepared.displaced.exists() && prepared.vault_dir.join(HEADER_FILE).is_file() {
                let _ = fs::remove_dir_all(&prepared.displaced);
            }
        }
        let _ = fs::remove_dir_all(&prepared.staging);
        prepared.finished = true;
        return Err(err);
    }

    if prepared.displaced.exists() && fs::remove_dir_all(&prepared.displaced).is_err() {
        // Leave the journal for recovery to finish cleanup; the restored vault is active.
        prepared.finished = true;
        return Ok(InPlaceRestoreResult {
            summary: prepared.summary.clone(),
            safety_copy: prepared.safety_copy.clone(),
        });
    }
    let _ = fs::remove_file(&prepared.journal);
    prepared.finished = true;
    Ok(InPlaceRestoreResult {
        summary: prepared.summary.clone(),
        safety_copy: prepared.safety_copy.clone(),
    })
}

/// Stages a verified restore next to `vault_dir` and keeps a verified encrypted
/// safety copy of the active vault. The caller must lock/close any open vault
/// session, then call [`commit_in_place_restore`].
pub fn prepare_in_place_restore(
    vault_dir: &Path,
    backup_path: &str,
    passphrase: &str,
) -> Result<PreparedInPlaceRestore> {
    prepare_passphrase_restore(vault_dir, backup_path, passphrase)
}

/// Stages a verified restore using the backup's 24-word recovery phrase. The
/// caller must lock/close any open vault session, then call
/// [`commit_in_place_restore`].
pub fn prepare_in_place_restore_with_recovery(
    vault_dir: &Path,
    backup_path: &str,
    phrase: &str,
) -> Result<PreparedInPlaceRestore> {
    prepare_recovery_restore(vault_dir, backup_path, phrase)
}

/// Rolls back or finishes an interrupted in-place restore for `vault_dir`.
pub fn recover_interrupted_restore(vault_dir: &Path) -> Result<()> {
    let journal_path = restore_journal_path(vault_dir);
    if !journal_path.is_file() {
        return Ok(());
    }
    let bytes = match fs::read(&journal_path) {
        Ok(bytes) => bytes,
        Err(e) => return Err(io_error("cannot read restore journal", &journal_path, &e)),
    };
    let journal: RestoreJournal = match serde_json::from_slice(&bytes) {
        Ok(journal) => journal,
        Err(_) => {
            if vault_dir.join(HEADER_FILE).is_file() {
                let _ = fs::remove_file(&journal_path);
                return Ok(());
            }
            return Err(JidarError::Storage(
                "restore journal is unreadable and the vault is missing".into(),
            ));
        }
    };
    if !paths_match(&journal.vault, vault_dir) {
        return Err(JidarError::Storage(
            "restore journal does not match this vault path".into(),
        ));
    }

    let staging_exists = journal.staging.is_dir();
    let displaced_exists = journal.displaced.is_dir();
    if vault_dir.join(HEADER_FILE).is_file() {
        if staging_exists {
            let _ = fs::remove_dir_all(&journal.staging);
        }
        if displaced_exists {
            let _ = fs::remove_dir_all(&journal.displaced);
        }
        let _ = fs::remove_file(&journal_path);
        return Ok(());
    }

    if displaced_exists {
        if fs::rename(&journal.displaced, vault_dir).is_err() {
            if journal.safety_copy.join(HEADER_FILE).is_file() {
                copy_dir_verified(&journal.safety_copy, vault_dir)?;
                let _ = fs::remove_dir_all(&journal.displaced);
            } else {
                return Err(JidarError::Storage(
                    "could not roll back the interrupted restore".into(),
                ));
            }
        }
        if staging_exists {
            let _ = fs::remove_dir_all(&journal.staging);
        }
        let _ = fs::remove_file(&journal_path);
        return Ok(());
    }

    if journal.safety_copy.join(HEADER_FILE).is_file() {
        copy_dir_verified(&journal.safety_copy, vault_dir)?;
    }
    if staging_exists {
        let _ = fs::remove_dir_all(&journal.staging);
    }
    let _ = fs::remove_file(&journal_path);
    Ok(())
}

/// Swaps the staged restored vault into place after the caller has locked and
/// closed the active session. Any error rolls the original vault back.
pub fn commit_in_place_restore(
    mut prepared: PreparedInPlaceRestore,
) -> Result<InPlaceRestoreResult> {
    commit_prepared_restore(&mut prepared, || Ok(()))
}

/// Restores a backup over the active vault at `vault_dir`, keeping an encrypted
/// safety copy of the previous vault. Fails closed before touching the active
/// vault when the passphrase is wrong or the backup fails verification.
pub fn restore_backup_in_place(
    vault_dir: &Path,
    backup_path: &str,
    passphrase: &str,
) -> Result<InPlaceRestoreResult> {
    let prepared = prepare_passphrase_restore(vault_dir, backup_path, passphrase)?;
    commit_in_place_restore(prepared)
}

/// Restores a backup over the active vault using its 24-word recovery phrase.
pub fn restore_backup_in_place_with_recovery(
    vault_dir: &Path,
    backup_path: &str,
    phrase: &str,
) -> Result<InPlaceRestoreResult> {
    let prepared = prepare_recovery_restore(vault_dir, backup_path, phrase)?;
    commit_in_place_restore(prepared)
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

    fn make_backup_source(dir: &Path, name: &str, pass: &str) -> (PathBuf, String) {
        let src = dir.join(name);
        let (vault, phrase) =
            Vault::create(&src, pass, Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock(pass).unwrap();
        let collection = session
            .create_collection("FromBackup", "book", "#3F6B5C", 0)
            .unwrap();
        session
            .import_file(
                &collection.id,
                "restored.txt",
                Some("text/plain"),
                b"restored data",
            )
            .unwrap();
        session
            .create_note(&collection.id, "Restored note", "Restored body")
            .unwrap();
        let backup_path = dir.join(format!("{name}.jbkp"));
        session
            .create_backup(backup_path.to_str().unwrap())
            .unwrap();
        drop(session);
        (backup_path, phrase.to_string())
    }

    fn make_active_vault(dir: &Path, name: &str, pass: &str) -> PathBuf {
        let active = dir.join(name);
        let (vault, _phrase) =
            Vault::create(&active, pass, Some(KdfParams::fast_for_tests())).unwrap();
        let session = vault.unlock(pass).unwrap();
        let collection = session
            .create_collection("Old", "archive", "#111111", 0)
            .unwrap();
        session
            .import_file(&collection.id, "old.txt", Some("text/plain"), b"old data")
            .unwrap();
        drop(session);
        active
    }

    fn assert_no_restore_leftovers(dir: &Path) {
        for entry in fs::read_dir(dir).unwrap() {
            let name = entry.unwrap().file_name().to_string_lossy().to_string();
            assert!(!name.contains(".restore-journal"), "leftover journal {name}");
            assert!(!name.ends_with(".tmp"), "leftover temp {name}");
        }
    }

    fn safety_copies(dir: &Path) -> Vec<String> {
        fs::read_dir(dir)
            .unwrap()
            .filter_map(|entry| {
                let name = entry.unwrap().file_name().to_string_lossy().to_string();
                name.contains(".pre-restore-").then_some(name)
            })
            .collect()
    }

    #[test]
    fn in_place_restore_replaces_active_vault_and_keeps_safety_copy() {
        let dir = temp_dir("inplace-ok");
        let (backup_path, _phrase) = make_backup_source(&dir, "source", "backup-pass");
        let active = make_active_vault(&dir, "vault", "old-pass");
        let old_header = fs::read(active.join(HEADER_FILE)).unwrap();

        let result = restore_backup_in_place(
            &active,
            backup_path.to_str().unwrap(),
            "backup-pass",
        )
        .unwrap();
        assert!(result.summary.entry_count >= 3);
        assert!(result.safety_copy.is_dir());
        let safety_name = result
            .safety_copy
            .file_name()
            .unwrap()
            .to_string_lossy()
            .to_string();
        assert!(
            safety_name.starts_with("vault.pre-restore-"),
            "unexpected safety name {safety_name}"
        );
        assert_eq!(safety_copies(&dir).len(), 1);
        assert_no_restore_leftovers(&dir);

        // The active vault is the backup: opens with the backup passphrase only.
        let restored = Vault::new(&active);
        let header = restored.header().unwrap();
        assert_eq!(header.vault_id, result.summary.vault_id);
        assert_ne!(fs::read(active.join(HEADER_FILE)).unwrap(), old_header);
        let session = restored.unlock("backup-pass").unwrap();
        let collections = session.list_collections().unwrap();
        assert_eq!(collections[0].name, "FromBackup");
        let files = session.list_files(&collections[0].id, false).unwrap();
        assert_eq!(
            session.read_file(&files[0].id).unwrap().as_slice(),
            b"restored data"
        );
        drop(session);
        assert!(matches!(
            restored.unlock("old-pass"),
            Err(JidarError::InvalidCredentials)
        ));

        // The safety copy is the previous vault: opens with the old passphrase only.
        let safety = Vault::new(&result.safety_copy);
        let old_session = safety.unlock("old-pass").unwrap();
        assert_eq!(old_session.list_collections().unwrap()[0].name, "Old");
        drop(old_session);
        assert!(matches!(
            safety.unlock("backup-pass"),
            Err(JidarError::InvalidCredentials)
        ));
    }

    #[test]
    fn in_place_restore_with_recovery_phrase_works() {
        let dir = temp_dir("inplace-recovery");
        let (backup_path, phrase) = make_backup_source(&dir, "source", "backup-pass");
        let active = make_active_vault(&dir, "vault", "old-pass");

        let result = restore_backup_in_place_with_recovery(
            &active,
            backup_path.to_str().unwrap(),
            &phrase,
        )
        .unwrap();
        let restored = Vault::new(&active);
        assert!(restored.unlock("backup-pass").is_ok());
        assert!(restored.unlock_with_recovery(&phrase).is_ok());
        assert!(restored.unlock("old-pass").is_err());
        let safety = Vault::new(&result.safety_copy);
        assert!(safety.unlock("old-pass").is_ok());
        assert_no_restore_leftovers(&dir);
    }

    #[test]
    fn wrong_passphrase_and_bad_backups_leave_active_vault_untouched() {
        let dir = temp_dir("inplace-bad");
        let (backup_path, phrase) = make_backup_source(&dir, "source", "backup-pass");
        let active = make_active_vault(&dir, "vault", "old-pass");
        let before_tree = collect_tree(&active).unwrap();
        let before_header = fs::read(active.join(HEADER_FILE)).unwrap();
        let before_db = fs::read(active.join(DB_FILE)).unwrap();

        // Wrong passphrase fails closed before any safety copy or staging.
        assert!(matches!(
            restore_backup_in_place(&active, backup_path.to_str().unwrap(), "wrong-pass"),
            Err(JidarError::InvalidCredentials)
        ));
        assert_eq!(collect_tree(&active).unwrap(), before_tree);
        assert_eq!(fs::read(active.join(HEADER_FILE)).unwrap(), before_header);
        assert_eq!(fs::read(active.join(DB_FILE)).unwrap(), before_db);
        assert!(safety_copies(&dir).is_empty());
        assert_no_restore_leftovers(&dir);

        // Wrong recovery phrase also fails closed.
        let other = RecoveryPhrase::generate().unwrap();
        assert!(matches!(
            restore_backup_in_place_with_recovery(
                &active,
                backup_path.to_str().unwrap(),
                other.as_str()
            ),
            Err(JidarError::InvalidRecoveryPhrase)
        ));
        assert_eq!(collect_tree(&active).unwrap(), before_tree);
        assert!(safety_copies(&dir).is_empty());

        // Tampered backup fails before touching the active vault.
        let mut bytes = fs::read(&backup_path).unwrap();
        let last = bytes.len() - 3;
        bytes[last] ^= 0x01;
        let tampered = dir.join("tampered.jbkp");
        fs::write(&tampered, &bytes).unwrap();
        assert!(matches!(
            restore_backup_in_place(&active, tampered.to_str().unwrap(), "backup-pass"),
            Err(JidarError::Integrity)
        ));
        assert_eq!(collect_tree(&active).unwrap(), before_tree);
        assert!(safety_copies(&dir).is_empty());

        // Truncated backup fails before touching the active vault.
        let truncated = dir.join("truncated.jbkp");
        fs::write(&truncated, &bytes[..bytes.len() / 2]).unwrap();
        assert!(restore_backup_in_place(
            &active,
            truncated.to_str().unwrap(),
            "backup-pass"
        )
        .is_err());
        assert_eq!(collect_tree(&active).unwrap(), before_tree);
        assert!(safety_copies(&dir).is_empty());
        assert_no_restore_leftovers(&dir);

        // The active vault still opens with the old passphrase and its data.
        let session = Vault::new(&active).unlock("old-pass").unwrap();
        assert_eq!(session.list_collections().unwrap()[0].name, "Old");
        drop(session);
        assert!(Vault::new(&active).unlock("backup-pass").is_err());

        // Recovery phrase is still valid for the original backup, untouched.
        assert!(verify_backup_with_recovery(backup_path.to_str().unwrap(), &phrase).is_ok());
    }

    #[test]
    fn failed_swap_rolls_back_to_original_vault() {
        let dir = temp_dir("inplace-rollback");
        let (backup_path, _phrase) = make_backup_source(&dir, "source", "backup-pass");
        let active = make_active_vault(&dir, "vault", "old-pass");

        let mut prepared =
            prepare_passphrase_restore(&active, backup_path.to_str().unwrap(), "backup-pass")
                .unwrap();
        let safety = prepared.safety_copy().to_path_buf();
        assert!(safety.is_dir());
        let err = commit_prepared_restore(&mut prepared, || {
            Err(JidarError::Storage("simulated swap failure".into()))
        })
        .unwrap_err();
        assert!(matches!(err, JidarError::Storage(_)), "{err:?}");
        assert_no_restore_leftovers(&dir);
        assert!(safety.is_dir());

        // The active vault is the original again and opens with the old passphrase.
        let restored = Vault::new(&active);
        let session = restored.unlock("old-pass").unwrap();
        assert_eq!(session.list_collections().unwrap()[0].name, "Old");
        drop(session);
        assert!(matches!(
            restored.unlock("backup-pass"),
            Err(JidarError::InvalidCredentials)
        ));

        // The safety copy also holds the original and opens with the old passphrase.
        let safety_session = Vault::new(&safety).unlock("old-pass").unwrap();
        assert_eq!(safety_session.list_collections().unwrap()[0].name, "Old");
    }

    #[test]
    fn interrupted_swap_is_recovered_on_next_open() {
        let dir = temp_dir("inplace-interrupt");
        let (backup_path, _phrase) = make_backup_source(&dir, "source", "backup-pass");
        let active = make_active_vault(&dir, "vault", "old-pass");

        let mut prepared =
            prepare_passphrase_restore(&active, backup_path.to_str().unwrap(), "backup-pass")
                .unwrap();
        let vault_dir = prepared.vault_dir.clone();
        let displaced = prepared.displaced.clone();
        let staging = prepared.staging.clone();
        let safety = prepared.safety_copy.clone();
        let journal = prepared.journal.clone();
        let journal_data = RestoreJournal {
            vault: vault_dir.clone(),
            displaced: displaced.clone(),
            staging: staging.clone(),
            safety_copy: safety.clone(),
        };
        crate::fsutil::write_atomic(
            &journal,
            &serde_json::to_vec(&journal_data).unwrap(),
            "test journal",
        )
        .unwrap();
        // Simulate a crash after moving the active vault aside but before
        // installing the staged vault: the vault path is briefly missing.
        fs::rename(&vault_dir, &displaced).unwrap();
        prepared.finished = true;
        drop(prepared);
        assert!(!vault_dir.exists());
        assert!(staging.is_dir());

        recover_interrupted_restore(&vault_dir).unwrap();
        assert!(vault_dir.join(HEADER_FILE).is_file());
        assert!(!staging.exists());
        assert!(!journal.exists());
        assert!(safety.is_dir());
        assert_no_restore_leftovers(&dir);

        let session = Vault::new(&vault_dir).unlock("old-pass").unwrap();
        assert_eq!(session.list_collections().unwrap()[0].name, "Old");
        drop(session);
        assert!(Vault::new(&vault_dir).unlock("backup-pass").is_err());
    }
}
