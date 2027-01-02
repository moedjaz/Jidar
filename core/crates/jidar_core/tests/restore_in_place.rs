use std::fs;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use jidar_core::api;
use jidar_core::crypto::KdfParams;
use jidar_core::Vault;

fn temp_dir(name: &str) -> PathBuf {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!(
        "jidar-restore-in-place-{name}-{}-{stamp}",
        std::process::id()
    ));
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn api_in_place_restore_locks_session_and_replaces_vault() {
    let dir = temp_dir("api");
    let source = dir.join("source");
    let (vault, _phrase) =
        Vault::create(&source, "backup-pass", Some(KdfParams::fast_for_tests())).unwrap();
    let source_session = vault.unlock("backup-pass").unwrap();
    let collection = source_session
        .create_collection("FromBackup", "book", "#3F6B5C", 0)
        .unwrap();
    source_session
        .import_file(&collection.id, "r.txt", Some("text/plain"), b"restored")
        .unwrap();
    let backup_path = dir.join("backup.jbkp");
    source_session
        .create_backup(backup_path.to_str().unwrap())
        .unwrap();
    drop(source_session);
    let backup_str = backup_path.to_str().unwrap().to_string();

    let active = dir.join("vault");
    let active_str = active.to_str().unwrap().to_string();
    api::create_vault(active_str.clone(), "old-pass".into()).unwrap();
    let handle = api::unlock_vault(active_str.clone(), "old-pass".into()).unwrap();
    let old = api::create_collection(
        handle,
        "Old".into(),
        "archive".into(),
        "#111111".into(),
        0,
    )
    .unwrap();
    assert_eq!(old.name, "Old");

    // Wrong passphrase fails closed and keeps the open session alive.
    let err = api::restore_backup_in_place(
        handle,
        active_str.clone(),
        backup_str.clone(),
        "wrong-pass".into(),
    )
    .unwrap_err();
    assert!(err.contains("invalid credentials"), "unexpected error: {err}");
    assert_eq!(api::list_collections(handle).unwrap().len(), 1);

    // A mismatched restore path is refused without touching the session.
    let err = api::restore_backup_in_place(
        handle,
        dir.join("other").to_str().unwrap().to_string(),
        backup_str.clone(),
        "backup-pass".into(),
    )
    .unwrap_err();
    assert!(err.contains("does not match"), "unexpected error: {err}");
    assert_eq!(api::list_collections(handle).unwrap().len(), 1);

    // A tampered backup fails before touching the open vault.
    let mut bytes = fs::read(&backup_path).unwrap();
    let last = bytes.len() - 3;
    bytes[last] ^= 0x01;
    let tampered = dir.join("tampered.jbkp");
    fs::write(&tampered, &bytes).unwrap();
    let err = api::restore_backup_in_place(
        handle,
        active_str.clone(),
        tampered.to_str().unwrap().to_string(),
        "backup-pass".into(),
    )
    .unwrap_err();
    assert!(err.contains("integrity"), "unexpected error: {err}");
    assert_eq!(api::list_collections(handle).unwrap().len(), 1);

    // The verified restore closes the session and swaps the vault in place.
    let extra_handle = api::unlock_vault(active_str.clone(), "old-pass".into()).unwrap();
    let result = api::restore_backup_in_place(
        handle,
        active_str.clone(),
        backup_str,
        "backup-pass".into(),
    )
    .unwrap();
    assert!(result.entry_count >= 3);
    assert!(!result.safety_copy.is_empty());
    let safety = PathBuf::from(&result.safety_copy);
    assert!(safety.is_dir());
    assert!(api::list_collections(handle).is_err());
    assert!(api::list_collections(extra_handle).is_err());

    // The active vault now opens with the backup passphrase.
    let restored_handle = api::unlock_vault(active_str.clone(), "backup-pass".into()).unwrap();
    let restored_collections = api::list_collections(restored_handle).unwrap();
    assert!(restored_collections.iter().any(|c| c.name == "FromBackup"));
    api::lock_vault(restored_handle).unwrap();

    // The old passphrase works on the safety copy, not on the restored vault.
    let safety_handle = api::unlock_vault(
        safety.to_str().unwrap().to_string(),
        "old-pass".into(),
    )
    .unwrap();
    let safety_collections = api::list_collections(safety_handle).unwrap();
    assert!(safety_collections.iter().any(|c| c.name == "Old"));
    api::lock_vault(safety_handle).unwrap();

    let err = api::unlock_vault(active_str, "old-pass".into()).unwrap_err();
    assert!(err.contains("invalid credentials"), "unexpected error: {err}");
}
