//! Regression tests for the MOED-7 security findings (H1-H3, M1-M5, M14, L4, L5, L8, L9).

use std::fs;
use std::path::PathBuf;

use jidar_core::api;
use jidar_core::crypto::{random_hex, KdfParams, MAX_PASSPHRASE_LEN, MIN_KDF_M_COST};
use jidar_core::header::{VaultHeader, DB_FILE, HEADER_FILE};
use jidar_core::links::{normalize_link, FETCH_METADATA_SETTING};
use jidar_core::recovery::RecoveryPhrase;
use jidar_core::{JidarError, Vault};

const PASS: &str = "correct horse battery staple";
const PASS2: &str = "a brand new passphrase";

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-security-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn create_vault(name: &str) -> (Vault, RecoveryPhrase, PathBuf) {
    let dir = temp_dir(name);
    let (vault, phrase) = Vault::create(&dir, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    (vault, phrase, dir)
}

#[test]
fn h3_header_rollback_is_rejected() {
    let (vault, _phrase, dir) = create_vault("rollback");
    let header_path = dir.join(HEADER_FILE);
    let old_header = fs::read(&header_path).unwrap();

    {
        let mut session = vault.unlock(PASS).unwrap();
        session.change_passphrase(PASS2).unwrap();
    }
    let new_header = fs::read(&header_path).unwrap();
    assert_ne!(old_header, new_header);
    assert!(vault.unlock(PASS2).is_ok());
    assert!(matches!(
        vault.unlock(PASS),
        Err(JidarError::InvalidCredentials)
    ));

    // Restoring the old header (an attacker or an old sync copy) must not
    // re-enable the old passphrase.
    fs::write(&header_path, &old_header).unwrap();
    assert!(matches!(
        vault.unlock(PASS),
        Err(JidarError::HeaderMismatch)
    ));
    // With the rolled-back header the new passphrase cannot even unwrap the
    // key, and the old passphrase is stopped by the database anchor.
    assert!(matches!(
        vault.unlock(PASS2),
        Err(JidarError::InvalidCredentials) | Err(JidarError::HeaderMismatch)
    ));

    // Putting the current header back works again.
    fs::write(&header_path, &new_header).unwrap();
    assert!(vault.unlock(PASS2).is_ok());
}

#[test]
fn h3_biometric_disable_cannot_be_rolled_back() {
    let (vault, _phrase, dir) = create_vault("biorollback");
    let header_path = dir.join(HEADER_FILE);
    let mut session = vault.unlock(PASS).unwrap();
    let secret = session.enroll_biometric().unwrap();
    let enrolled_header = fs::read(&header_path).unwrap();
    session.disable_biometric().unwrap();
    drop(session);

    assert!(vault.unlock_with_biometric(&secret).is_err());
    fs::write(&header_path, &enrolled_header).unwrap();
    assert!(matches!(
        vault.unlock_with_biometric(&secret),
        Err(JidarError::HeaderMismatch)
    ));
}

#[test]
fn h3_recovery_phrase_rotation_revokes_the_old_phrase() {
    let (vault, old_phrase, _dir) = create_vault("rotate");
    let mut session = vault.unlock(PASS).unwrap();
    let new_phrase = session.rotate_recovery_phrase().unwrap();
    assert_ne!(old_phrase.as_str(), new_phrase.as_str());
    drop(session);

    assert!(matches!(
        vault.unlock_with_recovery(old_phrase.as_str()),
        Err(JidarError::InvalidRecoveryPhrase)
    ));
    assert!(vault.unlock_with_recovery(new_phrase.as_str()).is_ok());
    // The passphrase still works after rotation.
    assert!(vault.unlock(PASS).is_ok());
}

#[test]
fn m2_change_passphrase_requires_the_current_one() {
    let dir = temp_dir("m2");
    let path = dir.to_str().unwrap().to_string();
    api::create_vault(path.clone(), PASS.to_string()).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS.to_string()).unwrap();

    let err = api::change_passphrase(handle, "not the passphrase".into(), PASS2.into()).unwrap_err();
    assert_eq!(err, "invalid credentials");
    assert!(api::unlock_vault(path.clone(), PASS2.to_string()).is_err());

    api::change_passphrase(handle, PASS.to_string(), PASS2.to_string()).unwrap();
    api::lock_vault(handle).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS2.to_string()).unwrap();
    api::lock_vault(handle).unwrap();

    // A recovery-phrase session resets the passphrase with the recovery phrase,
    // not with the old passphrase.
    let dir2 = temp_dir("m2-recovery");
    let path2 = dir2.to_str().unwrap().to_string();
    let phrase = api::create_vault(path2.clone(), PASS.to_string()).unwrap();
    let handle = api::unlock_vault_with_recovery(path2.clone(), phrase.clone()).unwrap();
    assert!(api::session_unlocked_with_recovery(handle).unwrap());
    let wrong = RecoveryPhrase::generate().unwrap();
    assert!(api::reset_passphrase_with_recovery(
        handle,
        wrong.as_str().to_string(),
        PASS2.to_string()
    )
    .is_err());
    api::reset_passphrase_with_recovery(handle, phrase, PASS2.to_string()).unwrap();
    api::lock_vault(handle).unwrap();
    assert!(api::unlock_vault(path2, PASS2.to_string()).is_ok());
}

#[test]
fn m3_missing_or_foreign_database_fails_closed() {
    let (vault, _phrase, dir) = create_vault("m3");
    let session = vault.unlock(PASS).unwrap();
    let collection = session.create_collection("Work", "briefcase", "#111111", 0).unwrap();
    session
        .import_file(&collection.id, "a.txt", Some("text/plain"), b"hello")
        .unwrap();
    drop(session);

    let db_path = dir.join(DB_FILE);
    let db_bytes = fs::read(&db_path).unwrap();

    // Missing database must not open as an empty vault.
    fs::remove_file(&db_path).unwrap();
    assert!(matches!(
        vault.unlock(PASS),
        Err(JidarError::VaultDatabaseMissing(_))
    ));
    // Nor may unlocking create a new one as a side effect.
    assert!(!db_path.exists());
    fs::write(&db_path, &db_bytes).unwrap();
    assert!(vault.unlock(PASS).is_ok());

    // A database from a different vault does not belong to this header.
    let (other_vault, _other_phrase, other_dir) = create_vault("m3-other");
    let other_session = other_vault.unlock(PASS).unwrap();
    drop(other_session);
    fs::copy(other_dir.join(DB_FILE), &db_path).unwrap();
    assert!(vault.unlock(PASS).is_err());

    // An unreadable (corrupt) database fails closed.
    fs::write(&db_path, b"not a database at all").unwrap();
    assert!(vault.unlock(PASS).is_err());
}

#[test]
fn m1_kdf_policy_bounds_are_enforced() {
    let params = KdfParams::fast_for_tests();
    params.validate().unwrap();

    let mut weak = params.clone();
    weak.m_cost = 512;
    assert!(weak.validate().is_err());
    assert!(weak.derive_kek("anything at all").is_err());

    let mut few_iterations = params.clone();
    few_iterations.t_cost = 1;
    assert!(few_iterations.validate().is_err());

    let mut huge = params.clone();
    huge.m_cost = 8 * 1024 * 1024;
    assert!(huge.validate().is_err());

    let mut bad_salt = params.clone();
    bad_salt.salt = vec![0u8; 7];
    assert!(bad_salt.validate().is_err());

    // A crafted header with weak parameters is rejected when read.
    let dir = temp_dir("m1");
    let header = VaultHeader {
        format_version: 1,
        epoch: 1,
        vault_id: "abc".into(),
        created_at: 0,
        passphrase: jidar_core::header::KeyWrap {
            kdf: weak,
            ciphertext: vec![0u8; 40],
        },
        recovery: jidar_core::header::KeyWrap {
            kdf: params.clone(),
            ciphertext: vec![0u8; 40],
        },
        biometric: None,
    };
    header.write(&dir.join(HEADER_FILE)).unwrap();
    assert!(VaultHeader::read(&dir.join(HEADER_FILE)).is_err());
    let _ = MIN_KDF_M_COST;
}

#[test]
fn m5_recovery_phrase_whitespace_and_case_variants_unlock() {
    let (vault, phrase, dir) = create_vault("m5");
    let canonical = phrase.as_str().to_string();

    let spaced = canonical.replace(' ', "  ");
    let mut with_newline = canonical.clone();
    with_newline.insert_str(0, "\n");
    with_newline.push_str("\n\t");
    let upper = canonical.to_uppercase();

    for variant in [spaced, with_newline, upper] {
        assert!(vault.unlock_with_recovery(&variant).is_ok(), "variant failed");
    }

    // A backup restored with a re-spaced phrase still verifies.
    let session = vault.unlock(PASS).unwrap();
    let collection = session.create_collection("Docs", "folder", "#222222", 0).unwrap();
    session
        .create_note(&collection.id, "N", "B")
        .unwrap();
    let backup = dir.join("m5.jidbkp");
    session.create_backup(backup.to_str().unwrap()).unwrap();
    let double = canonical.split(' ').collect::<Vec<_>>().join("\n");
    assert!(jidar_core::backup::verify_backup_with_recovery(
        backup.to_str().unwrap(),
        &double
    )
    .is_ok());
}

#[test]
fn l9_passphrase_length_bounds() {
    let dir = temp_dir("l9");
    assert!(matches!(
        Vault::create(&dir.join("short"), "short", Some(KdfParams::fast_for_tests())),
        Err(JidarError::Crypto(_))
    ));
    let long = "x".repeat(MAX_PASSPHRASE_LEN + 1);
    assert!(matches!(
        Vault::create(&dir.join("long"), &long, Some(KdfParams::fast_for_tests())),
        Err(JidarError::Crypto(_))
    ));
    let (vault, _phrase) =
        Vault::create(&dir.join("ok"), "long-enough-pass", Some(KdfParams::fast_for_tests())).unwrap();
    let mut session = vault.unlock("long-enough-pass").unwrap();
    assert!(session.change_passphrase("short").is_err());
    assert!(session.change_passphrase(&long).is_err());
    assert!(session.change_passphrase("another long passphrase").is_ok());
}

#[test]
fn l4_deleting_a_collection_removes_blobs_and_search_rows() {
    let (vault, _phrase, dir) = create_vault("l4");
    let session = vault.unlock(PASS).unwrap();
    let collection = session.create_collection("Temp", "trash", "#123456", 0).unwrap();
    let file = session
        .import_file(&collection.id, "secret.txt", Some("text/plain"), b"unique-token-xyzzy")
        .unwrap();
    session
        .create_note(&collection.id, "Note", "zzz-unique-note-token")
        .unwrap();

    let blob_dir = dir.join("blobs").join(&file.id);
    assert!(blob_dir.exists());
    assert!(!session
        .search_global("zzz-unique-note-token", &Default::default())
        .unwrap()
        .is_empty());

    session.delete_collection(&collection.id).unwrap();
    assert!(!blob_dir.exists());
    assert!(session
        .search_global("zzz-unique-note-token", &Default::default())
        .unwrap()
        .is_empty());
    assert!(session.list_files(&collection.id, true).unwrap().is_empty());
}

#[test]
fn l5_cross_collection_references_are_rejected() {
    let (vault, _phrase, _dir) = create_vault("l5");
    let session = vault.unlock(PASS).unwrap();
    let a = session.create_collection("A", "folder", "#111111", 0).unwrap();
    let b = session.create_collection("B", "folder", "#222222", 0).unwrap();
    let tag_a = session.create_tag(&a.id, "Tag A", "#ffffff").unwrap();
    let note_a = session.create_note(&a.id, "N", "body").unwrap();
    let note_b = session.create_note(&b.id, "N", "body").unwrap();
    let file_b = session
        .import_file(&b.id, "f.txt", Some("text/plain"), b"data")
        .unwrap();
    let folder_a = session.create_folder(&a.id, None, "Folder A").unwrap();

    // Tag from another collection.
    assert!(session.add_item_tag("note", &note_b.id, &tag_a.id).is_err());
    assert!(session.add_note_tag(&note_b.id, &tag_a.id).is_err());
    assert!(session.add_item_tag("note", &note_a.id, &tag_a.id).is_ok());

    // Favourite in the wrong collection.
    assert!(session.add_favourite(&a.id, "note", &note_b.id).is_err());
    assert!(session.add_favourite(&b.id, "note", &note_b.id).is_ok());

    // Folder parent and file moves across collections.
    let child = session.create_folder(&b.id, Some(&folder_a.id), "Child");
    assert!(child.is_err());
    assert!(session.move_file(&file_b.id, Some(&folder_a.id)).is_err());
    let folder_b = session.create_folder(&b.id, None, "Folder B").unwrap();
    assert!(session.move_file(&file_b.id, Some(&folder_b.id)).is_ok());
}

#[test]
fn l8_fetch_setting_is_enforced_in_core() {
    let (vault, _phrase, _dir) = create_vault("l8");
    let session = vault.unlock(PASS).unwrap();
    let collection = session.create_collection("Links", "link", "#333333", 0).unwrap();
    session.set_setting(FETCH_METADATA_SETTING, "false").unwrap();
    let link = session
        .add_link(&collection.id, None, "https://example.com/page", "")
        .unwrap();
    let err = session.enrichment_target(&link.id).unwrap_err();
    assert!(err.to_string().contains("disabled"), "{err}");
    // Enabling the setting lets the target through (no network is touched here).
    session.set_setting(FETCH_METADATA_SETTING, "true").unwrap();
    let (kind, url) = session.enrichment_target(&link.id).unwrap();
    assert_eq!(kind, "web_page");
    assert!(url.starts_with("https://"));
}

#[test]
fn n4_pre_release_backup_format_reports_a_plain_message() {
    let dir = temp_dir("n4");
    let path = dir.join("old.jbkp");
    let mut bytes = b"JIDBKP01".to_vec();
    bytes.extend_from_slice(&[0u8; 64]);
    fs::write(&path, &bytes).unwrap();
    let err = jidar_core::backup::verify_backup(path.to_str().unwrap(), PASS).unwrap_err();
    assert!(matches!(err, JidarError::Storage(_)), "{err:?}");
    assert!(err.to_string().contains("older pre-release build"), "{err}");
}

#[test]
fn h2_link_input_rejects_local_targets() {
    for raw in [
        "http://localhost:8080",
        "http://127.0.0.1/admin",
        "http://192.168.1.1/",
        "http://169.254.169.254/latest/meta-data/",
        "https://[::1]/",
    ] {
        assert!(normalize_link(raw).is_err(), "{raw} should be rejected");
    }
    assert!(normalize_link("https://example.com/article").is_ok());
}

#[test]
fn n1_document_favourites_and_tags_resolve_their_collection() {
    let (vault, _phrase, _dir) = create_vault("n1");
    let session = vault.unlock(PASS).unwrap();
    let collection = session.create_collection("Docs", "folder", "#111111", 0).unwrap();
    let doc = session
        .create_document(
            &collection.id,
            None,
            "passport",
            "Passport",
            "P123",
            None,
            None,
            "",
            &[],
        )
        .unwrap();
    let tag = session.create_tag(&collection.id, "Personal", "#ffffff").unwrap();

    assert!(session.add_favourite(&collection.id, "document", &doc.id).is_ok());
    let favourites = session.list_favourites(&collection.id).unwrap();
    assert!(favourites.iter().any(|(t, id)| t == "document" && id == &doc.id));
    assert!(session.add_item_tag("document", &doc.id, &tag.id).is_ok());
    let tags = session.list_item_tags(&collection.id).unwrap();
    assert!(tags
        .iter()
        .any(|(t, id, tid)| t == "document" && id == &doc.id && tid == &tag.id));
    session.remove_item_tag("document", &doc.id, &tag.id).unwrap();
    assert!(session.list_item_tags(&collection.id).unwrap().is_empty());
}

#[test]
fn n2_recovery_rotation_requires_the_current_passphrase() {
    let dir = temp_dir("n2");
    let path = dir.to_str().unwrap().to_string();
    let old_phrase = api::create_vault(path.clone(), PASS.to_string()).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS.to_string()).unwrap();

    let err = api::rotate_recovery_phrase(handle, "wrong passphrase".into()).unwrap_err();
    assert_eq!(err, "invalid credentials");
    assert!(api::unlock_vault_with_recovery(path.clone(), old_phrase.clone()).is_ok());

    let new_phrase = api::rotate_recovery_phrase(handle, PASS.to_string()).unwrap();
    assert_ne!(new_phrase, old_phrase);
    api::lock_vault(handle).unwrap();
    assert!(api::unlock_vault_with_recovery(path.clone(), old_phrase).is_err());
    assert!(api::unlock_vault_with_recovery(path, new_phrase).is_ok());
}

