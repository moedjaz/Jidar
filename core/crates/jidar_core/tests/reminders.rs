use std::fs;

use jidar_core::crypto::random_hex;
use jidar_core::{api, KdfParams, Vault};

fn temp_dir(name: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-reminder-tests-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn reminders_crud_encrypt_and_persist_across_reopen() {
    let dir = temp_dir("crud");
    let (vault, _phrase) = Vault::create(
        &dir,
        "correct horse battery staple",
        Some(KdfParams::fast_for_tests()),
    )
    .unwrap();
    let session = vault.unlock("correct horse battery staple").unwrap();
    let personal = session
        .create_collection("Personal", "folder", "#3F6B5C", 0)
        .unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#222222", 1)
        .unwrap();
    let note = session
        .create_note(&personal.id, "Passport copy", "stored in drawer")
        .unwrap();
    let now = 1_800_000_000i64;
    let reminder = session
        .create_reminder(
            &personal.id,
            "Renew passport",
            "Bring the old passport",
            now,
            "note",
            &note.id,
        )
        .unwrap();
    assert_eq!(reminder.title, "Renew passport");
    assert_eq!(reminder.note, "Bring the old passport");
    assert_eq!(reminder.remind_at, now);
    assert_eq!(reminder.item_type, "note");
    assert_eq!(reminder.item_id, note.id);
    assert!(!reminder.done);

    // Plaintext metadata must not appear anywhere in the encrypted database.
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    assert!(!db_bytes
        .windows(b"Renew passport".len())
        .any(|w| w == b"Renew passport"));
    assert!(!db_bytes
        .windows(b"Bring the old passport".len())
        .any(|w| w == b"Bring the old passport"));

    let listed = session.list_reminders(&personal.id).unwrap();
    assert_eq!(listed, vec![reminder.clone()]);
    assert!(session.list_reminders(&work.id).unwrap().is_empty());
    drop(session);

    // Reopen the vault: the reminder survives locking and unlocking.
    let session = vault.unlock("correct horse battery staple").unwrap();
    let reopened = session.list_reminders(&personal.id).unwrap();
    assert_eq!(reopened.len(), 1);
    assert_eq!(reopened[0].id, reminder.id);
    assert_eq!(reopened[0].title, "Renew passport");
    assert_eq!(reopened[0].note, "Bring the old passport");

    let updated = session
        .update_reminder(
            &reminder.id,
            "Renew passport at embassy",
            "Book an appointment",
            now + 3600,
            "",
            "",
            true,
        )
        .unwrap();
    assert_eq!(updated.title, "Renew passport at embassy");
    assert_eq!(updated.note, "Book an appointment");
    assert_eq!(updated.remind_at, now + 3600);
    assert!(updated.item_type.is_empty());
    assert!(updated.item_id.is_empty());
    assert!(updated.done);

    let toggled = session.set_reminder_done(&reminder.id, false).unwrap();
    assert!(!toggled.done);
    assert_eq!(
        session.get_reminder(&reminder.id).unwrap().title,
        "Renew passport at embassy"
    );

    session.delete_reminder(&reminder.id).unwrap();
    assert!(session.list_reminders(&personal.id).unwrap().is_empty());
    assert!(session.get_reminder(&reminder.id).is_err());
    assert!(session.delete_reminder(&reminder.id).is_err());
}

#[test]
fn reminders_validate_inputs_and_reject_cross_collection_links() {
    let dir = temp_dir("validate");
    let (vault, _phrase) = Vault::create(
        &dir,
        "correct horse battery staple",
        Some(KdfParams::fast_for_tests()),
    )
    .unwrap();
    let session = vault.unlock("correct horse battery staple").unwrap();
    let personal = session
        .create_collection("Personal", "folder", "#3F6B5C", 0)
        .unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#222222", 1)
        .unwrap();
    let work_note = session
        .create_note(&work.id, "Work note", "body")
        .unwrap();
    let when = 1_800_000_000i64;

    assert!(session
        .create_reminder(&personal.id, "  ", "", when, "", "")
        .is_err());
    assert!(session
        .create_reminder(&personal.id, "Title", "", 0, "", "")
        .is_err());
    assert!(session
        .create_reminder(&personal.id, "Title", "", when, "bogus", "x")
        .is_err());
    assert!(session
        .create_reminder(&personal.id, "Title", "", when, "note", "")
        .is_err());
    assert!(session
        .create_reminder(&personal.id, "Title", "", when, "note", &work_note.id)
        .is_err());
    assert!(session
        .create_reminder(&work.id, "Title", "", when, "note", &work_note.id)
        .is_ok());
    assert!(session
        .create_reminder(
            &personal.id,
            &"x".repeat(201),
            "",
            when,
            "",
            ""
        )
        .is_err());
    let ok = session
        .create_reminder(&personal.id, "Trim me", "  note  ", when, "", "")
        .unwrap();
    assert_eq!(ok.title, "Trim me");
    assert_eq!(ok.note, "note");
}

#[test]
fn reminders_are_removed_with_their_collection_and_through_the_bridge() {
    let dir = temp_dir("bridge");
    let vault_path = dir.join("vault");
    let path = vault_path.to_str().unwrap().to_string();
    let (_vault, _phrase) = Vault::create(
        &vault_path,
        "correct horse battery staple",
        Some(KdfParams::fast_for_tests()),
    )
    .unwrap();
    let handle = api::unlock_vault(path.clone(), "correct horse battery staple".to_string()).unwrap();
    let collection = api::create_collection(
        handle,
        "Personal".to_string(),
        "folder".to_string(),
        "#3F6B5C".to_string(),
        0,
    )
    .unwrap();
    let created = api::create_reminder(
        handle,
        collection.id.clone(),
        "Call the clinic".to_string(),
        "Ask about the follow-up".to_string(),
        1_800_000_000,
        String::new(),
        String::new(),
    )
    .unwrap();
    let listed = api::list_reminders(handle, collection.id.clone()).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].title, "Call the clinic");
    let updated = api::update_reminder(
        handle,
        created.id.clone(),
        "Call the clinic tomorrow".to_string(),
        String::new(),
        1_800_000_600,
        String::new(),
        String::new(),
        false,
    )
    .unwrap();
    assert_eq!(updated.title, "Call the clinic tomorrow");
    let done = api::set_reminder_done(handle, created.id.clone(), true).unwrap();
    assert!(done.done);
    api::delete_collection(handle, collection.id.clone()).unwrap();
    assert!(api::list_reminders(handle, collection.id).unwrap().is_empty());
    api::lock_vault(handle).unwrap();
}
