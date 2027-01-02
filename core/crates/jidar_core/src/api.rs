//! Thin bridge-facing API for Flutter.
//!
//! Dart receives an opaque session handle and plaintext only for display. Keys never
//! leave Rust memory.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use crate::backup::{self, BackupInfo, BackupSummary};
use crate::collections::Collection;
use crate::error::JidarError;
use crate::files::{FileRecord, StorageUsage};
use crate::folders::Folder;
use crate::notes::Note;
use crate::search::SearchHit;
use crate::tags::Tag;
use crate::throttle;
use crate::vault::{Session, Vault};

#[derive(Clone, Debug)]
pub struct BridgeCollection {
    pub id: String,
    pub name: String,
    pub icon: String,
    pub colour: String,
    pub sort_order: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeFile {
    pub id: String,
    pub collection_id: String,
    pub folder_id: String,
    pub name: String,
    pub mime_type: String,
    pub size_bytes: i64,
    pub chunk_count: i64,
    pub deleted_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeNote {
    pub id: String,
    pub collection_id: String,
    pub title: String,
    pub body: String,
    pub deleted_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeFolder {
    pub id: String,
    pub collection_id: String,
    pub parent_id: String,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct BridgeSearchHit {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
}

#[derive(Clone, Debug)]
pub struct BridgeStorageUsage {
    pub used_bytes: i64,
    pub file_count: i64,
    pub note_count: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeFavourite {
    pub item_type: String,
    pub item_id: String,
}

#[derive(Clone, Debug)]
pub struct BridgeTag {
    pub id: String,
    pub collection_id: String,
    pub name: String,
    pub colour: String,
}

#[derive(Clone, Debug)]
pub struct BridgeNoteTag {
    pub note_id: String,
    pub tag_id: String,
}

#[derive(Clone, Debug)]
pub struct BridgeVideoStream {
    pub id: String,
    pub url: String,
    pub mime_type: String,
    pub size_bytes: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeBackupInfo {
    pub destination: String,
    pub bytes: i64,
    pub entry_count: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeBackupSummary {
    pub vault_id: String,
    pub created_at: i64,
    pub entry_count: i64,
    pub backup_bytes: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeRestoreResult {
    pub vault_id: String,
    pub created_at: i64,
    pub entry_count: i64,
    pub backup_bytes: i64,
    pub safety_copy: String,
}

fn registry() -> &'static Mutex<HashMap<u64, Arc<Mutex<Session>>>> {
    static SESSIONS: OnceLock<Mutex<HashMap<u64, Arc<Mutex<Session>>>>> = OnceLock::new();
    SESSIONS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn registry_lock() -> std::sync::MutexGuard<'static, HashMap<u64, Arc<Mutex<Session>>>> {
    // A panic must never brick the vault: recover the registry if it was poisoned.
    registry().lock().unwrap_or_else(|p| p.into_inner())
}

fn next_handle() -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    NEXT.fetch_add(1, Ordering::SeqCst)
}

fn err(e: JidarError) -> String {
    e.to_string()
}

/// Looks up a session without holding the registry lock during the call.
fn session(handle: u64) -> Result<Arc<Mutex<Session>>, String> {
    let guard = registry_lock();
    guard
        .get(&handle)
        .cloned()
        .ok_or_else(|| "vault is locked".to_string())
}

pub(crate) fn with_session<T>(
    handle: u64,
    f: impl FnOnce(&mut Session) -> Result<T, JidarError>,
) -> Result<T, String> {
    let session = session(handle)?;
    let mut guard = session.lock().unwrap_or_else(|p| p.into_inner());
    f(&mut guard).map_err(err)
}

fn to_bridge_collection(c: Collection) -> BridgeCollection {
    BridgeCollection {
        id: c.id,
        name: c.name,
        icon: c.icon,
        colour: c.colour,
        sort_order: c.sort_order,
    }
}

fn to_bridge_file(f: FileRecord, folder_id: Option<String>) -> BridgeFile {
    BridgeFile {
        id: f.id,
        collection_id: f.collection_id,
        folder_id: folder_id.unwrap_or_default(),
        name: f.name,
        mime_type: f.mime_type.unwrap_or_default(),
        size_bytes: f.size_bytes,
        chunk_count: f.chunk_count,
        deleted_at: f.deleted_at.unwrap_or(0),
        created_at: f.created_at,
        updated_at: f.updated_at,
    }
}

fn to_bridge_note(n: Note) -> BridgeNote {
    BridgeNote {
        id: n.id,
        collection_id: n.collection_id,
        title: n.title,
        body: n.body,
        deleted_at: n.deleted_at.unwrap_or(0),
        created_at: n.created_at,
        updated_at: n.updated_at,
    }
}

fn to_bridge_folder(f: Folder) -> BridgeFolder {
    BridgeFolder {
        id: f.id,
        collection_id: f.collection_id,
        parent_id: f.parent_id.unwrap_or_default(),
        name: f.name,
    }
}

fn to_bridge_hit(h: SearchHit) -> BridgeSearchHit {
    BridgeSearchHit {
        item_type: h.item_type,
        item_id: h.item_id,
        title: h.title,
    }
}

pub fn vault_exists(path: String) -> bool {
    let _ = backup::recover_interrupted_restore(std::path::Path::new(&path));
    Vault::new(path).exists()
}

/// Creates a new vault and returns its one-time 24-word recovery phrase.
pub fn create_vault(path: String, passphrase: String) -> Result<String, String> {
    let (_vault, phrase) = Vault::create(path, &passphrase, None).map_err(err)?;
    Ok(phrase.to_string())
}

fn throttled<T>(
    key: &str,
    attempt: impl FnOnce() -> Result<T, JidarError>,
) -> Result<T, JidarError> {
    throttle::check(key)?;
    match attempt() {
        Ok(value) => {
            throttle::record_success(key);
            Ok(value)
        }
        Err(e) => {
            if matches!(
                e,
                JidarError::InvalidCredentials | JidarError::InvalidRecoveryPhrase
            ) {
                throttle::record_failure(key);
            }
            Err(e)
        }
    }
}

fn register(session: Session) -> Result<u64, String> {
    let handle = next_handle();
    registry_lock().insert(handle, Arc::new(Mutex::new(session)));
    Ok(handle)
}

/// Unlocks a vault with the passphrase and returns an opaque session handle.
pub fn unlock_vault(path: String, passphrase: String) -> Result<u64, String> {
    let _ = backup::recover_interrupted_restore(std::path::Path::new(&path));
    let key = throttle::key(std::path::Path::new(&path));
    let session = throttled(&key, || Vault::new(path).unlock(&passphrase)).map_err(err)?;
    register(session)
}

/// Unlocks a vault with the 24-word recovery phrase and returns a session handle.
pub fn unlock_vault_with_recovery(path: String, phrase: String) -> Result<u64, String> {
    let _ = backup::recover_interrupted_restore(std::path::Path::new(&path));
    let key = throttle::key(std::path::Path::new(&path));
    let session =
        throttled(&key, || Vault::new(path).unlock_with_recovery(&phrase)).map_err(err)?;
    register(session)
}

/// Locks a session: stops its streams, zeroizes its keys and drops the handle.
pub fn lock_vault(handle: u64) -> Result<(), String> {
    crate::media_stream::stop_for_handle(handle);
    let session = registry_lock().remove(&handle);
    if let Some(session) = session {
        let mut guard = session.lock().unwrap_or_else(|p| p.into_inner());
        guard.lock();
    }
    Ok(())
}

/// Changes the passphrase after verifying the current one against the vault header.
pub fn change_passphrase(
    handle: u64,
    current_passphrase: String,
    new_passphrase: String,
) -> Result<(), String> {
    with_session(handle, |s| {
        s.verify_passphrase(&current_passphrase)?;
        s.change_passphrase(&new_passphrase)
    })
}

/// Resets the passphrase for a session that was opened with the recovery
/// phrase, after re-verifying that phrase.
pub fn reset_passphrase_with_recovery(
    handle: u64,
    phrase: String,
    new_passphrase: String,
) -> Result<(), String> {
    with_session(handle, |s| {
        s.verify_recovery_phrase(&phrase)?;
        s.change_passphrase(&new_passphrase)
    })
}

/// True when this session was opened with the recovery phrase.
pub fn session_unlocked_with_recovery(handle: u64) -> Result<bool, String> {
    with_session(handle, |s| Ok(s.unlocked_with_recovery()))
}

/// Issues a fresh recovery phrase and invalidates the previous one. The
/// current passphrase is re-verified so an unattended unlocked session cannot
/// mint a durable recovery credential on its own.
pub fn rotate_recovery_phrase(handle: u64, current_passphrase: String) -> Result<String, String> {
    with_session(handle, |s| {
        s.verify_passphrase(&current_passphrase)?;
        s.rotate_recovery_phrase().map(|p| p.to_string())
    })
}

pub fn list_collections(handle: u64) -> Result<Vec<BridgeCollection>, String> {
    with_session(handle, |s| s.list_collections())
        .map(|list| list.into_iter().map(to_bridge_collection).collect())
}

pub fn create_collection(
    handle: u64,
    name: String,
    icon: String,
    colour: String,
    sort_order: i64,
) -> Result<BridgeCollection, String> {
    with_session(handle, |s| {
        s.create_collection(&name, &icon, &colour, sort_order)
    })
    .map(to_bridge_collection)
}

pub fn update_collection(
    handle: u64,
    id: String,
    name: String,
    icon: String,
    colour: String,
    sort_order: i64,
) -> Result<(), String> {
    with_session(handle, |s| {
        s.update_collection(&id, &name, &icon, &colour, sort_order)
    })
}

pub fn rename_collection(handle: u64, id: String, name: String) -> Result<(), String> {
    with_session(handle, |s| s.rename_collection(&id, &name))
}

pub fn delete_collection(handle: u64, id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_collection(&id))
}

/// Moves an item (file, note, document, secret or link) to another collection,
/// re-wrapping file keys under the destination collection key.
pub fn move_item(
    handle: u64,
    item_type: String,
    item_id: String,
    target_collection_id: String,
) -> Result<(), String> {
    with_session(handle, |s| {
        s.move_item(&item_type, &item_id, &target_collection_id)
    })
}

pub fn list_files(
    handle: u64,
    collection_id: String,
    include_deleted: bool,
) -> Result<Vec<BridgeFile>, String> {
    with_session(handle, |s| {
        let files = s.list_files(&collection_id, include_deleted)?;
        let mut out = Vec::with_capacity(files.len());
        for f in files {
            let folder_id: Option<String> = s
                .conn()?
                .query_row(
                    "SELECT folder_id FROM files WHERE id = ?1",
                    rusqlite::params![f.id],
                    |r| r.get(0),
                )
                .ok()
                .flatten();
            out.push(to_bridge_file(f, folder_id));
        }
        Ok(out)
    })
}

pub fn import_file(
    handle: u64,
    collection_id: String,
    name: String,
    mime_type: String,
    data: Vec<u8>,
) -> Result<BridgeFile, String> {
    with_session(handle, |s| {
        let mime = if mime_type.is_empty() {
            None
        } else {
            Some(mime_type.as_str())
        };
        s.import_file(&collection_id, &name, mime, &data)
    })
    .map(|f| to_bridge_file(f, None))
}

pub fn read_file(handle: u64, file_id: String) -> Result<Vec<u8>, String> {
    with_session(handle, |s| s.read_file(&file_id)).map(|v| v.to_vec())
}

pub fn read_file_range(
    handle: u64,
    file_id: String,
    offset: u64,
    len: u64,
) -> Result<Vec<u8>, String> {
    with_session(handle, |s| s.read_file_range(&file_id, offset, len)).map(|v| v.to_vec())
}

pub fn verify_file(handle: u64, file_id: String) -> Result<(), String> {
    with_session(handle, |s| s.verify_file(&file_id))
}

/// Starts a loopback-only decrypting stream for a video file and returns its
/// one-session capability URL. The stream is closed by `stop_video_stream` or
/// when the vault locks.
pub fn start_video_stream(handle: u64, file_id: String) -> Result<BridgeVideoStream, String> {
    let (name, mime_type, size_bytes) = with_session(handle, |s| s.file_stream_info(&file_id))?;
    let stream_file_id = file_id.clone();
    let reader: crate::media_stream::RangeReader = Arc::new(move |offset, len| {
        with_session(handle, |s| s.read_file_range(&stream_file_id, offset, len))
    });
    let runtime = crate::media_stream::start(handle, &name, &mime_type, size_bytes, reader)?;
    Ok(BridgeVideoStream {
        id: runtime.id,
        url: runtime.url,
        mime_type: runtime.content_type,
        size_bytes: size_bytes as i64,
    })
}

/// Stops a loopback video stream and closes its listener.
pub fn stop_video_stream(id: String) -> Result<(), String> {
    crate::media_stream::stop(&id);
    Ok(())
}

/// Stores an encrypted display thumbnail for a file in the vault blob store.
pub fn set_file_thumbnail(handle: u64, file_id: String, data: Vec<u8>) -> Result<(), String> {
    with_session(handle, |s| s.set_file_thumbnail(&file_id, &data))
}

/// Returns the decrypted display thumbnail for a file, or `None` when absent.
pub fn read_file_thumbnail(handle: u64, file_id: String) -> Result<Option<Vec<u8>>, String> {
    with_session(handle, |s| s.read_file_thumbnail(&file_id))
}

pub fn rename_file(handle: u64, file_id: String, new_name: String) -> Result<(), String> {
    with_session(handle, |s| s.rename_file(&file_id, &new_name))
}

pub fn move_file(handle: u64, file_id: String, folder_id: String) -> Result<(), String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        s.move_file(&file_id, folder)
    })
}

pub fn export_file(handle: u64, file_id: String, destination: String) -> Result<(), String> {
    with_session(handle, |s| s.export_file(&file_id, &destination))
}

pub fn delete_file(handle: u64, file_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_file(&file_id))
}

pub fn restore_file(handle: u64, file_id: String) -> Result<(), String> {
    with_session(handle, |s| s.restore_file(&file_id))
}

pub fn purge_file(handle: u64, file_id: String) -> Result<(), String> {
    with_session(handle, |s| s.purge_file(&file_id))
}

pub fn storage_usage(handle: u64, collection_id: String) -> Result<BridgeStorageUsage, String> {
    with_session(handle, |s| s.storage_usage(&collection_id)).map(|u: StorageUsage| {
        BridgeStorageUsage {
            used_bytes: u.used_bytes,
            file_count: u.file_count,
            note_count: u.note_count,
        }
    })
}

pub fn list_folders(handle: u64, collection_id: String) -> Result<Vec<BridgeFolder>, String> {
    with_session(handle, |s| s.list_folders(&collection_id))
        .map(|list| list.into_iter().map(to_bridge_folder).collect())
}

pub fn create_folder(
    handle: u64,
    collection_id: String,
    parent_id: String,
    name: String,
) -> Result<BridgeFolder, String> {
    with_session(handle, |s| {
        let parent = if parent_id.is_empty() {
            None
        } else {
            Some(parent_id.as_str())
        };
        s.create_folder(&collection_id, parent, &name)
    })
    .map(to_bridge_folder)
}

pub fn rename_folder(handle: u64, folder_id: String, new_name: String) -> Result<(), String> {
    with_session(handle, |s| s.rename_folder(&folder_id, &new_name))
}

pub fn delete_folder(handle: u64, folder_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_folder(&folder_id))
}

pub fn list_notes(
    handle: u64,
    collection_id: String,
    include_deleted: bool,
) -> Result<Vec<BridgeNote>, String> {
    with_session(handle, |s| s.list_notes(&collection_id, include_deleted))
        .map(|list| list.into_iter().map(to_bridge_note).collect())
}

pub fn create_note(
    handle: u64,
    collection_id: String,
    title: String,
    body: String,
) -> Result<BridgeNote, String> {
    with_session(handle, |s| s.create_note(&collection_id, &title, &body)).map(to_bridge_note)
}

pub fn update_note(
    handle: u64,
    note_id: String,
    title: String,
    body: String,
) -> Result<BridgeNote, String> {
    with_session(handle, |s| s.update_note(&note_id, &title, &body)).map(to_bridge_note)
}

pub fn delete_note(handle: u64, note_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_note(&note_id))
}

pub fn restore_note(handle: u64, note_id: String) -> Result<(), String> {
    with_session(handle, |s| s.restore_note(&note_id))
}

pub fn purge_note(handle: u64, note_id: String) -> Result<(), String> {
    with_session(handle, |s| s.purge_note(&note_id))
}

pub fn search(
    handle: u64,
    collection_id: String,
    query: String,
) -> Result<Vec<BridgeSearchHit>, String> {
    with_session(handle, |s| s.search(&collection_id, &query))
        .map(|list| list.into_iter().map(to_bridge_hit).collect())
}

pub fn add_favourite(
    handle: u64,
    collection_id: String,
    item_type: String,
    item_id: String,
) -> Result<(), String> {
    with_session(handle, |s| {
        s.add_favourite(&collection_id, &item_type, &item_id)
    })
}

pub fn remove_favourite(handle: u64, item_type: String, item_id: String) -> Result<(), String> {
    with_session(handle, |s| s.remove_favourite(&item_type, &item_id))
}

pub fn list_favourites(handle: u64, collection_id: String) -> Result<Vec<BridgeFavourite>, String> {
    with_session(handle, |s| s.list_favourites(&collection_id)).map(|list| {
        list.into_iter()
            .map(|(item_type, item_id)| BridgeFavourite { item_type, item_id })
            .collect()
    })
}

fn to_bridge_tag(t: Tag) -> BridgeTag {
    BridgeTag {
        id: t.id,
        collection_id: t.collection_id,
        name: t.name,
        colour: t.colour,
    }
}

pub fn list_tags(handle: u64, collection_id: String) -> Result<Vec<BridgeTag>, String> {
    with_session(handle, |s| s.list_tags(&collection_id))
        .map(|list| list.into_iter().map(to_bridge_tag).collect())
}

pub fn create_tag(
    handle: u64,
    collection_id: String,
    name: String,
    colour: String,
) -> Result<BridgeTag, String> {
    with_session(handle, |s| s.create_tag(&collection_id, &name, &colour)).map(to_bridge_tag)
}

pub fn delete_tag(handle: u64, tag_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_tag(&tag_id))
}

pub fn add_note_tag(handle: u64, note_id: String, tag_id: String) -> Result<(), String> {
    with_session(handle, |s| s.add_note_tag(&note_id, &tag_id))
}

pub fn remove_note_tag(handle: u64, note_id: String, tag_id: String) -> Result<(), String> {
    with_session(handle, |s| s.remove_note_tag(&note_id, &tag_id))
}

pub fn list_note_tags(handle: u64, collection_id: String) -> Result<Vec<BridgeNoteTag>, String> {
    with_session(handle, |s| s.list_note_tags(&collection_id)).map(|list| {
        list.into_iter()
            .map(|(note_id, tag_id)| BridgeNoteTag { note_id, tag_id })
            .collect()
    })
}

fn to_bridge_backup_summary(s: BackupSummary) -> BridgeBackupSummary {
    BridgeBackupSummary {
        vault_id: s.vault_id,
        created_at: s.created_at as i64,
        entry_count: s.entry_count as i64,
        backup_bytes: s.backup_bytes as i64,
    }
}

/// Writes a self-contained encrypted backup of the open vault to `destination`.
pub fn create_backup(handle: u64, destination: String) -> Result<BridgeBackupInfo, String> {
    with_session(handle, |s| s.create_backup(&destination)).map(|i: BackupInfo| BridgeBackupInfo {
        destination: i.destination,
        bytes: i.bytes as i64,
        entry_count: i.entry_count as i64,
    })
}

pub fn verify_backup(path: String, passphrase: String) -> Result<BridgeBackupSummary, String> {
    backup::verify_backup(&path, &passphrase)
        .map(to_bridge_backup_summary)
        .map_err(err)
}

pub fn verify_backup_with_recovery(
    path: String,
    phrase: String,
) -> Result<BridgeBackupSummary, String> {
    backup::verify_backup_with_recovery(&path, &phrase)
        .map(to_bridge_backup_summary)
        .map_err(err)
}

pub fn restore_backup(
    path: String,
    destination: String,
    passphrase: String,
) -> Result<BridgeBackupSummary, String> {
    backup::restore_backup(&path, &destination, &passphrase)
        .map(to_bridge_backup_summary)
        .map_err(err)
}

pub fn restore_backup_with_recovery(
    path: String,
    destination: String,
    phrase: String,
) -> Result<BridgeBackupSummary, String> {
    backup::restore_backup_with_recovery(&path, &destination, &phrase)
        .map(to_bridge_backup_summary)
        .map_err(err)
}

enum ApiRestoreSecret<'a> {
    Passphrase(&'a str),
    RecoveryPhrase(&'a str),
}

fn vault_paths_match(a: &std::path::Path, b: &std::path::Path) -> bool {
    if a == b {
        return true;
    }
    match (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        (Ok(x), Ok(y)) => x == y,
        _ => false,
    }
}

fn close_sessions_for_vault(vault_dir: &std::path::Path) {
    let removed: Vec<Arc<Mutex<Session>>> = {
        let mut reg = registry_lock();
        let ids: Vec<u64> = reg
            .iter()
            .filter_map(|(id, arc)| {
                let dir = arc
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .vault_dir()
                    .to_path_buf();
                vault_paths_match(&dir, vault_dir).then_some(*id)
            })
            .collect();
        ids.into_iter().filter_map(|id| reg.remove(&id)).collect()
    };
    for arc in removed {
        let mut guard = arc.lock().unwrap_or_else(|p| p.into_inner());
        guard.lock();
    }
}

fn restore_backup_in_place_impl(
    handle: u64,
    vault_path: String,
    backup_path: String,
    secret: ApiRestoreSecret<'_>,
) -> Result<BridgeRestoreResult, String> {
    let session_arc = session(handle)?;
    let mut guard = session_arc.lock().unwrap_or_else(|p| p.into_inner());
    let session_dir = guard.vault_dir().to_path_buf();
    if !vault_paths_match(&session_dir, std::path::Path::new(&vault_path)) {
        return Err("restore path does not match the open vault".to_string());
    }
    let prepared = match secret {
        ApiRestoreSecret::Passphrase(passphrase) => {
            backup::prepare_in_place_restore(&session_dir, &backup_path, passphrase)
        }
        ApiRestoreSecret::RecoveryPhrase(phrase) => {
            backup::prepare_in_place_restore_with_recovery(&session_dir, &backup_path, phrase)
        }
    }
    .map_err(err)?;
    guard.lock();
    drop(guard);
    drop(session_arc);
    close_sessions_for_vault(&session_dir);
    let result = backup::commit_in_place_restore(prepared).map_err(err)?;
    let summary = result.summary;
    Ok(BridgeRestoreResult {
        vault_id: summary.vault_id,
        created_at: summary.created_at as i64,
        entry_count: summary.entry_count as i64,
        backup_bytes: summary.backup_bytes as i64,
        safety_copy: result.safety_copy.to_string_lossy().to_string(),
    })
}

/// Replaces the active vault at `vault_path` with a verified backup in place.
/// The current session is locked and closed before the directory swap; an
/// encrypted safety copy of the previous vault is kept beside it. On any error
/// the original vault is rolled back and stays openable.
pub fn restore_backup_in_place(
    handle: u64,
    vault_path: String,
    backup_path: String,
    passphrase: String,
) -> Result<BridgeRestoreResult, String> {
    restore_backup_in_place_impl(
        handle,
        vault_path,
        backup_path,
        ApiRestoreSecret::Passphrase(&passphrase),
    )
}

/// Replaces the active vault with a backup verified by its 24-word recovery
/// phrase. See [`restore_backup_in_place`].
pub fn restore_backup_in_place_with_recovery(
    handle: u64,
    vault_path: String,
    backup_path: String,
    phrase: String,
) -> Result<BridgeRestoreResult, String> {
    restore_backup_in_place_impl(
        handle,
        vault_path,
        backup_path,
        ApiRestoreSecret::RecoveryPhrase(&phrase),
    )
}

#[derive(Clone, Debug)]
pub struct BridgeSecret {
    pub id: String,
    pub collection_id: String,
    pub folder_id: String,
    pub kind: String,
    pub title: String,
    pub username: String,
    pub url: String,
    pub notes: String,
    pub expiry: i64,
    pub deleted_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeItemTag {
    pub item_type: String,
    pub item_id: String,
    pub tag_id: String,
}

fn to_bridge_secret(s: crate::secrets::Secret) -> BridgeSecret {
    BridgeSecret {
        id: s.id,
        collection_id: s.collection_id,
        folder_id: s.folder_id.unwrap_or_default(),
        kind: s.kind,
        title: s.title,
        username: s.username,
        url: s.url,
        notes: s.notes,
        expiry: s.expiry.unwrap_or(0),
        deleted_at: s.deleted_at.unwrap_or(0),
        created_at: s.created_at,
        updated_at: s.updated_at,
    }
}

pub fn list_secrets(
    handle: u64,
    collection_id: String,
    include_deleted: bool,
) -> Result<Vec<BridgeSecret>, String> {
    with_session(handle, |s| s.list_secrets(&collection_id, include_deleted))
        .map(|list| list.into_iter().map(to_bridge_secret).collect())
}

#[allow(clippy::too_many_arguments)]
pub fn create_secret(
    handle: u64,
    collection_id: String,
    folder_id: String,
    kind: String,
    title: String,
    username: String,
    value: String,
    url: String,
    notes: String,
    expiry: i64,
) -> Result<BridgeSecret, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        let exp = if expiry > 0 { Some(expiry) } else { None };
        s.create_secret(
            &collection_id,
            folder,
            &kind,
            &title,
            &username,
            &value,
            &url,
            &notes,
            exp,
        )
    })
    .map(to_bridge_secret)
}

#[allow(clippy::too_many_arguments)]
pub fn update_secret(
    handle: u64,
    secret_id: String,
    folder_id: String,
    kind: String,
    title: String,
    username: String,
    value: String,
    url: String,
    notes: String,
    expiry: i64,
) -> Result<BridgeSecret, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        let exp = if expiry > 0 { Some(expiry) } else { None };
        s.update_secret(
            &secret_id, folder, &kind, &title, &username, &value, &url, &notes, exp,
        )
    })
    .map(to_bridge_secret)
}

/// Re-authenticates with the passphrase and returns the secret's plaintext value.
pub fn reveal_secret(handle: u64, secret_id: String, passphrase: String) -> Result<String, String> {
    with_session(handle, |s| {
        let key = format!("{}#reveal", throttle::key(s.vault_dir()));
        throttled(&key, || s.reveal_secret(&secret_id, &passphrase))
    })
}

pub fn delete_secret(handle: u64, secret_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_secret(&secret_id))
}

pub fn restore_secret(handle: u64, secret_id: String) -> Result<(), String> {
    with_session(handle, |s| s.restore_secret(&secret_id))
}

pub fn purge_secret(handle: u64, secret_id: String) -> Result<(), String> {
    with_session(handle, |s| s.purge_secret(&secret_id))
}

pub fn add_item_tag(
    handle: u64,
    item_type: String,
    item_id: String,
    tag_id: String,
) -> Result<(), String> {
    with_session(handle, |s| s.add_item_tag(&item_type, &item_id, &tag_id))
}

pub fn remove_item_tag(
    handle: u64,
    item_type: String,
    item_id: String,
    tag_id: String,
) -> Result<(), String> {
    with_session(handle, |s| s.remove_item_tag(&item_type, &item_id, &tag_id))
}

pub fn list_item_tags(handle: u64, collection_id: String) -> Result<Vec<BridgeItemTag>, String> {
    with_session(handle, |s| s.list_item_tags(&collection_id)).map(|list| {
        list.into_iter()
            .map(|(item_type, item_id, tag_id)| BridgeItemTag {
                item_type,
                item_id,
                tag_id,
            })
            .collect()
    })
}

#[derive(Clone, Debug)]
pub struct BridgeDocumentField {
    pub label: String,
    pub value: String,
}

#[derive(Clone, Debug)]
pub struct BridgeDocument {
    pub id: String,
    pub collection_id: String,
    pub folder_id: String,
    pub category: String,
    pub title: String,
    pub number: String,
    pub issue_date: i64,
    pub expiry: i64,
    pub notes: String,
    pub custom_fields: Vec<BridgeDocumentField>,
    pub file_ids: Vec<String>,
    pub attachments: Vec<BridgeFile>,
    pub deleted_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeExpiringItem {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
    pub expiry: i64,
    pub days_left: i64,
}

fn to_bridge_document(d: crate::documents::Document) -> BridgeDocument {
    BridgeDocument {
        id: d.id,
        collection_id: d.collection_id,
        folder_id: d.folder_id.unwrap_or_default(),
        category: d.category,
        title: d.title,
        number: d.number,
        issue_date: d.issue_date.unwrap_or(0),
        expiry: d.expiry.unwrap_or(0),
        notes: d.notes,
        custom_fields: d
            .custom_fields
            .into_iter()
            .map(|f| BridgeDocumentField {
                label: f.label,
                value: f.value,
            })
            .collect(),
        file_ids: d.file_ids,
        attachments: d
            .attachments
            .into_iter()
            .map(|f| to_bridge_file(f, None))
            .collect(),
        deleted_at: d.deleted_at.unwrap_or(0),
        created_at: d.created_at,
        updated_at: d.updated_at,
    }
}

fn fields_to_core(fields: Vec<BridgeDocumentField>) -> Vec<crate::documents::DocumentField> {
    fields
        .into_iter()
        .map(|f| crate::documents::DocumentField {
            label: f.label,
            value: f.value,
        })
        .collect()
}

pub fn import_document_image(
    handle: u64,
    document_id: String,
    name: String,
    mime_type: String,
    data: Vec<u8>,
) -> Result<BridgeFile, String> {
    with_session(handle, |s| {
        let mime = if mime_type.is_empty() {
            None
        } else {
            Some(mime_type.as_str())
        };
        s.import_document_image(&document_id, &name, mime, &data)
    })
    .map(|f| to_bridge_file(f, None))
}

pub fn list_documents(
    handle: u64,
    collection_id: String,
    include_deleted: bool,
) -> Result<Vec<BridgeDocument>, String> {
    with_session(handle, |s| {
        s.list_documents(&collection_id, include_deleted)
    })
    .map(|list| list.into_iter().map(to_bridge_document).collect())
}

#[allow(clippy::too_many_arguments)]
pub fn create_document(
    handle: u64,
    collection_id: String,
    folder_id: String,
    category: String,
    title: String,
    number: String,
    issue_date: i64,
    expiry: i64,
    notes: String,
    custom_fields: Vec<BridgeDocumentField>,
) -> Result<BridgeDocument, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        let issue = if issue_date > 0 {
            Some(issue_date)
        } else {
            None
        };
        let exp = if expiry > 0 { Some(expiry) } else { None };
        s.create_document(
            &collection_id,
            folder,
            &category,
            &title,
            &number,
            issue,
            exp,
            &notes,
            &fields_to_core(custom_fields),
        )
    })
    .map(to_bridge_document)
}

#[allow(clippy::too_many_arguments)]
pub fn update_document(
    handle: u64,
    document_id: String,
    folder_id: String,
    category: String,
    title: String,
    number: String,
    issue_date: i64,
    expiry: i64,
    notes: String,
    custom_fields: Vec<BridgeDocumentField>,
) -> Result<BridgeDocument, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        let issue = if issue_date > 0 {
            Some(issue_date)
        } else {
            None
        };
        let exp = if expiry > 0 { Some(expiry) } else { None };
        s.update_document(
            &document_id,
            folder,
            &category,
            &title,
            &number,
            issue,
            exp,
            &notes,
            &fields_to_core(custom_fields),
        )
    })
    .map(to_bridge_document)
}

pub fn delete_document(handle: u64, document_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_document(&document_id))
}

pub fn restore_document(handle: u64, document_id: String) -> Result<(), String> {
    with_session(handle, |s| s.restore_document(&document_id))
}

pub fn purge_document(handle: u64, document_id: String) -> Result<(), String> {
    with_session(handle, |s| s.purge_document(&document_id))
}

pub fn attach_document_file(
    handle: u64,
    document_id: String,
    file_id: String,
) -> Result<(), String> {
    with_session(handle, |s| s.attach_document_file(&document_id, &file_id))
}

pub fn detach_document_file(
    handle: u64,
    document_id: String,
    file_id: String,
) -> Result<(), String> {
    with_session(handle, |s| s.detach_document_file(&document_id, &file_id))
}

pub fn expiring_items(
    handle: u64,
    collection_id: String,
    within_days: i64,
) -> Result<Vec<BridgeExpiringItem>, String> {
    with_session(handle, |s| s.expiring_items(&collection_id, within_days)).map(|list| {
        list.into_iter()
            .map(|i| BridgeExpiringItem {
                item_type: i.item_type,
                item_id: i.item_id,
                title: i.title,
                expiry: i.expiry,
                days_left: i.days_left,
            })
            .collect()
    })
}

#[derive(Clone, Debug)]
pub struct BridgeReminder {
    pub id: String,
    pub collection_id: String,
    pub title: String,
    pub note: String,
    pub remind_at: i64,
    pub item_type: String,
    pub item_id: String,
    pub done: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

fn to_bridge_reminder(r: crate::reminders::Reminder) -> BridgeReminder {
    BridgeReminder {
        id: r.id,
        collection_id: r.collection_id,
        title: r.title,
        note: r.note,
        remind_at: r.remind_at,
        item_type: r.item_type,
        item_id: r.item_id,
        done: r.done,
        created_at: r.created_at,
        updated_at: r.updated_at,
    }
}

pub fn list_reminders(
    handle: u64,
    collection_id: String,
) -> Result<Vec<BridgeReminder>, String> {
    with_session(handle, |s| s.list_reminders(&collection_id))
        .map(|list| list.into_iter().map(to_bridge_reminder).collect())
}

pub fn create_reminder(
    handle: u64,
    collection_id: String,
    title: String,
    note: String,
    remind_at: i64,
    item_type: String,
    item_id: String,
) -> Result<BridgeReminder, String> {
    with_session(handle, |s| {
        s.create_reminder(
            &collection_id,
            &title,
            &note,
            remind_at,
            &item_type,
            &item_id,
        )
    })
    .map(to_bridge_reminder)
}

pub fn update_reminder(
    handle: u64,
    reminder_id: String,
    title: String,
    note: String,
    remind_at: i64,
    item_type: String,
    item_id: String,
    done: bool,
) -> Result<BridgeReminder, String> {
    with_session(handle, |s| {
        s.update_reminder(
            &reminder_id,
            &title,
            &note,
            remind_at,
            &item_type,
            &item_id,
            done,
        )
    })
    .map(to_bridge_reminder)
}

pub fn set_reminder_done(
    handle: u64,
    reminder_id: String,
    done: bool,
) -> Result<BridgeReminder, String> {
    with_session(handle, |s| s.set_reminder_done(&reminder_id, done))
        .map(to_bridge_reminder)
}

pub fn delete_reminder(handle: u64, reminder_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_reminder(&reminder_id))
}

#[derive(Clone, Debug)]
pub struct BridgePlaylistEntry {
    pub title: String,
    pub url: String,
}

#[derive(Clone, Debug)]
pub struct BridgeLink {
    pub id: String,
    pub collection_id: String,
    pub folder_id: String,
    pub kind: String,
    pub url: String,
    pub title: String,
    pub description: String,
    pub site: String,
    pub duration_secs: i64,
    pub published_at: String,
    pub playlist: Vec<BridgePlaylistEntry>,
    pub notes: String,
    pub status: String,
    pub has_thumbnail: bool,
    pub deleted_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
}

fn to_bridge_link(l: crate::links::Link) -> BridgeLink {
    BridgeLink {
        id: l.id,
        collection_id: l.collection_id,
        folder_id: l.folder_id.unwrap_or_default(),
        kind: l.kind,
        url: l.url,
        title: l.title,
        description: l.description,
        site: l.site,
        duration_secs: l.duration_secs.unwrap_or(0),
        published_at: l.published_at.unwrap_or_default(),
        playlist: l
            .playlist
            .into_iter()
            .map(|p| BridgePlaylistEntry {
                title: p.title,
                url: p.url,
            })
            .collect(),
        notes: l.notes,
        status: l.status,
        has_thumbnail: l.has_thumbnail,
        deleted_at: l.deleted_at.unwrap_or(0),
        created_at: l.created_at,
        updated_at: l.updated_at,
    }
}

pub fn list_links(
    handle: u64,
    collection_id: String,
    include_deleted: bool,
) -> Result<Vec<BridgeLink>, String> {
    with_session(handle, |s| s.list_links(&collection_id, include_deleted))
        .map(|list| list.into_iter().map(to_bridge_link).collect())
}

pub fn add_link(
    handle: u64,
    collection_id: String,
    folder_id: String,
    url: String,
    notes: String,
) -> Result<BridgeLink, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        s.add_link(&collection_id, folder, &url, &notes)
    })
    .map(to_bridge_link)
}

pub fn update_link(
    handle: u64,
    link_id: String,
    folder_id: String,
    title: String,
    notes: String,
) -> Result<BridgeLink, String> {
    with_session(handle, |s| {
        let folder = if folder_id.is_empty() {
            None
        } else {
            Some(folder_id.as_str())
        };
        s.update_link(&link_id, folder, &title, &notes)
    })
    .map(to_bridge_link)
}

/// Fetches metadata for a link over the network (the only network path in Jidar).
/// The download runs outside the session lock so the vault stays responsive and
/// can be locked while it is in flight.
pub fn enrich_link(handle: u64, link_id: String) -> Result<BridgeLink, String> {
    let (kind, url) = with_session(handle, |s| s.enrichment_target(&link_id))?;
    let fetched = crate::fetch::fetch_link_preview(&kind, &url);
    match fetched {
        Ok((metadata, thumbnail)) => {
            with_session(handle, |s| s.apply_enrichment(&link_id, metadata, thumbnail))
                .map(to_bridge_link)
        }
        Err(e) => {
            let _ = with_session(handle, |s| s.mark_link_failed(&link_id));
            Err(err(e))
        }
    }
}

pub fn delete_link(handle: u64, link_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_link(&link_id))
}

pub fn restore_link(handle: u64, link_id: String) -> Result<(), String> {
    with_session(handle, |s| s.restore_link(&link_id))
}

pub fn purge_link(handle: u64, link_id: String) -> Result<(), String> {
    with_session(handle, |s| s.purge_link(&link_id))
}

pub fn link_thumbnail(handle: u64, link_id: String) -> Result<Vec<u8>, String> {
    with_session(handle, |s| s.link_thumbnail(&link_id))
}

pub fn get_setting(handle: u64, key: String, default_value: String) -> Result<String, String> {
    with_session(handle, |s| s.get_setting(&key, &default_value))
}

pub fn set_setting(handle: u64, key: String, value: String) -> Result<(), String> {
    with_session(handle, |s| s.set_setting(&key, &value))
}

#[derive(Clone, Debug)]
pub struct BridgeGlobalHit {
    pub item_type: String,
    pub item_id: String,
    pub title: String,
    pub collection_id: String,
    pub collection_name: String,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug)]
pub struct BridgeSmartFolder {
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

fn to_bridge_global(h: crate::search::GlobalSearchHit) -> BridgeGlobalHit {
    BridgeGlobalHit {
        item_type: h.item_type,
        item_id: h.item_id,
        title: h.title,
        collection_id: h.collection_id,
        collection_name: h.collection_name,
        created_at: h.created_at,
        updated_at: h.updated_at,
    }
}

fn to_bridge_smart(f: crate::smart_folders::SmartFolder) -> BridgeSmartFolder {
    BridgeSmartFolder {
        id: f.id,
        collection_id: f.collection_id,
        name: f.name,
        query: f.query,
        types: f.types,
        tag_ids: f.tag_ids,
        days: f.days,
        favourites_only: f.favourites_only,
        created_at: f.created_at,
    }
}

#[allow(clippy::too_many_arguments)]
pub fn search_global(
    handle: u64,
    query: String,
    item_types: Vec<String>,
    collection_ids: Vec<String>,
    tag_ids: Vec<String>,
    updated_after: i64,
    updated_before: i64,
    favourites_only: bool,
) -> Result<Vec<BridgeGlobalHit>, String> {
    let filters = crate::search::SearchFilters {
        item_types,
        collection_ids,
        tag_ids,
        updated_after: if updated_after > 0 { Some(updated_after) } else { None },
        updated_before: if updated_before > 0 { Some(updated_before) } else { None },
        favourites_only,
    };
    with_session(handle, |s| s.search_global(&query, &filters))
        .map(|hits| hits.into_iter().map(to_bridge_global).collect())
}

pub fn recent_items(handle: u64, limit: i64) -> Result<Vec<BridgeGlobalHit>, String> {
    with_session(handle, |s| s.recent_items(limit.max(0) as usize))
        .map(|hits| hits.into_iter().map(to_bridge_global).collect())
}

pub fn list_smart_folders(handle: u64, collection_id: String) -> Result<Vec<BridgeSmartFolder>, String> {
    with_session(handle, |s| s.list_smart_folders(&collection_id))
        .map(|list| list.into_iter().map(to_bridge_smart).collect())
}

#[allow(clippy::too_many_arguments)]
pub fn create_smart_folder(
    handle: u64,
    collection_id: String,
    name: String,
    query: String,
    types: Vec<String>,
    tag_ids: Vec<String>,
    days: i64,
    favourites_only: bool,
) -> Result<BridgeSmartFolder, String> {
    with_session(handle, |s| {
        s.create_smart_folder(
            &collection_id,
            &name,
            &query,
            &types,
            &tag_ids,
            days,
            favourites_only,
        )
    })
    .map(to_bridge_smart)
}

pub fn delete_smart_folder(handle: u64, smart_folder_id: String) -> Result<(), String> {
    with_session(handle, |s| s.delete_smart_folder(&smart_folder_id))
}

pub fn run_smart_folder(handle: u64, smart_folder_id: String) -> Result<Vec<BridgeGlobalHit>, String> {
    with_session(handle, |s| s.run_smart_folder(&smart_folder_id))
        .map(|hits| hits.into_iter().map(to_bridge_global).collect())
}

/// Creates (or replaces) the platform unlock wrap and returns its 32-byte secret
/// as opaque bytes. The caller must gate this secret behind the OS user-presence
/// check, store it protected by the OS (DPAPI on Windows, the Keystore on
/// Android) and zeroize its copy as soon as it is stored.
pub fn biometric_enroll(handle: u64) -> Result<Vec<u8>, String> {
    with_session(handle, |s| s.enroll_biometric())
}

/// True when the vault at `path` has a platform unlock wrap enrolled.
pub fn biometric_enrolled(path: String) -> Result<bool, String> {
    Vault::new(path).has_biometric().map_err(err)
}

/// Removes the platform unlock wrap. The passphrase and recovery phrase still work.
pub fn biometric_disable(handle: u64) -> Result<(), String> {
    with_session(handle, |s| s.disable_biometric())
}

/// Unlocks a vault with a platform unlock secret and returns a session handle.
pub fn unlock_vault_with_biometric(path: String, secret: Vec<u8>) -> Result<u64, String> {
    let _ = backup::recover_interrupted_restore(std::path::Path::new(&path));
    // A platform unlock secret is random, so its failures are not password guessing:
    // keep its throttle separate from the passphrase count.
    let key = format!("{}#biometric", throttle::key(std::path::Path::new(&path)));
    let session = throttled(&key, || Vault::new(path).unlock_with_biometric(&secret))
        .map_err(err)?;
    register(session)
}
