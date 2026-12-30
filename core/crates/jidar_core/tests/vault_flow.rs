use std::fs;
use std::path::PathBuf;

use jidar_core::api;
use jidar_core::crypto::random_hex;
use jidar_core::{JidarError, KdfParams, Vault, CHUNK_SIZE};

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-vault-tests-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn create_vault(name: &str) -> (Vault, String, PathBuf) {
    let dir = temp_dir(name);
    let (vault, phrase) = Vault::create(
        &dir,
        "correct horse battery staple",
        Some(KdfParams::fast_for_tests()),
    )
    .unwrap();
    (vault, phrase.to_string(), dir)
}

#[test]
fn create_unlock_and_wrong_passphrase() {
    let (vault, _phrase, _dir) = create_vault("unlock");
    let session = vault.unlock("correct horse battery staple").unwrap();
    assert!(!session.is_locked());
    assert_eq!(session.vault_id().len(), 32);

    assert!(matches!(
        vault.unlock("wrong passphrase"),
        Err(JidarError::InvalidCredentials)
    ));
}

#[test]
fn creating_twice_fails() {
    let (vault, _phrase, dir) = create_vault("twice");
    assert!(matches!(
        Vault::create(&dir, "again", Some(KdfParams::fast_for_tests())),
        Err(JidarError::VaultExists(_))
    ));
    assert!(vault.exists());
}

#[test]
fn recovery_phrase_unlocks_and_is_strict() {
    let (vault, phrase, _dir) = create_vault("recovery");
    let session = vault.unlock_with_recovery(&phrase).unwrap();
    assert_eq!(session.list_collections().unwrap().len(), 0);

    // A different valid phrase must fail closed.
    let other = jidar_core::RecoveryPhrase::generate().unwrap();
    assert!(vault.unlock_with_recovery(other.as_str()).is_err());

    // Garbage fails validation.
    assert!(matches!(
        vault.unlock_with_recovery("not a real phrase"),
        Err(JidarError::InvalidRecoveryPhrase)
    ));
}

#[test]
fn passphrase_change_rewraps_only_and_keeps_data_readable() {
    let (vault, _phrase, _dir) = create_vault("change");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let learning = session
        .create_collection("Learning", "book", "#3F6B5C", 1)
        .unwrap();
    let data = b"the quick brown fox jumps over the lazy dog".to_vec();
    let file = session
        .import_file(&learning.id, "notes.txt", Some("text/plain"), &data)
        .unwrap();

    let header_before = vault.header().unwrap();
    drop(session);

    vault
        .change_passphrase("correct horse battery staple", "a new passphrase")
        .unwrap();

    let header_after = vault.header().unwrap();
    assert_eq!(header_before.vault_id, header_after.vault_id);
    assert_eq!(header_before.created_at, header_after.created_at);
    assert_ne!(
        header_before.passphrase.ciphertext,
        header_after.passphrase.ciphertext
    );
    assert_ne!(
        header_before.passphrase.kdf.salt,
        header_after.passphrase.kdf.salt
    );
    // Recovery wrapper untouched.
    assert_eq!(header_before.recovery, header_after.recovery);

    assert!(matches!(
        vault.unlock("correct horse battery staple"),
        Err(JidarError::InvalidCredentials)
    ));
    let session = vault.unlock("a new passphrase").unwrap();
    let collections = session.list_collections().unwrap();
    assert_eq!(collections.len(), 1);
    assert_eq!(collections[0].name, "Learning");
    assert_eq!(
        session.read_file(&file.id).unwrap().as_slice(),
        data.as_slice()
    );
}

#[test]
fn collections_crud_and_encrypted_metadata() {
    let (vault, _phrase, dir) = create_vault("collections");
    let session = vault.unlock("correct horse battery staple").unwrap();

    let a = session
        .create_collection("Learning", "book", "#111111", 1)
        .unwrap();
    let b = session
        .create_collection("Finance", "wallet", "#222222", 2)
        .unwrap();

    let listed = session.list_collections().unwrap();
    assert_eq!(listed.len(), 2);
    assert_eq!(listed[0], a);
    assert_eq!(listed[1], b);

    session.rename_collection(&a.id, "Deep Learning").unwrap();
    session
        .update_collection(&b.id, "Finance", "wallet", "#333333", 0)
        .unwrap();
    let listed = session.list_collections().unwrap();
    assert_eq!(listed[0].id, b.id);
    assert_eq!(listed[0].colour, "#333333");
    assert_eq!(listed[1].name, "Deep Learning");

    // Metadata must not appear in plaintext anywhere on disk.
    drop(session);
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    let header_bytes = fs::read(dir.join("header")).unwrap();
    for needle in [b"Deep Learning".as_slice(), b"Finance", b"#333333"] {
        assert!(!db_bytes.windows(needle.len()).any(|w| w == needle));
        assert!(!header_bytes.windows(needle.len()).any(|w| w == needle));
    }

    let session = vault.unlock("correct horse battery staple").unwrap();
    session.delete_collection(&a.id).unwrap();
    assert_eq!(session.list_collections().unwrap().len(), 1);
    assert!(matches!(
        session.delete_collection(&a.id),
        Err(JidarError::NotFound(_))
    ));
}

#[test]
fn file_encryption_round_trip_ranges_and_recently_deleted() {
    let (vault, _phrase, dir) = create_vault("files");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#444444", 0)
        .unwrap();

    let mut data = Vec::with_capacity(CHUNK_SIZE * 2 + 123);
    for i in 0..(CHUNK_SIZE * 2 + 123) {
        data.push((i % 253) as u8);
    }
    let file = session
        .import_file(
            &work.id,
            "report.bin",
            Some("application/octet-stream"),
            &data,
        )
        .unwrap();
    assert_eq!(file.size_bytes as usize, data.len());
    assert_eq!(file.chunk_count, 3);

    let read = session.read_file(&file.id).unwrap();
    assert_eq!(read.as_slice(), data.as_slice());

    // Range across a chunk boundary.
    let start = (CHUNK_SIZE - 50) as u64;
    let range = session.read_file_range(&file.id, start, 200).unwrap();
    assert_eq!(
        range.as_slice(),
        &data[start as usize..(start + 200) as usize]
    );

    session.verify_file(&file.id).unwrap();
    assert_eq!(session.list_files(&work.id, false).unwrap().len(), 1);

    // No plaintext bytes of the file on disk.
    let mut found_plaintext = false;
    for entry in fs::read_dir(dir.join("blobs").join(&file.id)).unwrap() {
        let bytes = fs::read(entry.unwrap().path()).unwrap();
        if bytes.windows(32).any(|w| w == &data[..32]) {
            found_plaintext = true;
        }
    }
    assert!(!found_plaintext);

    // Recently deleted: soft delete, restore, then purge.
    session.delete_file(&file.id).unwrap();
    assert_eq!(session.list_files(&work.id, false).unwrap().len(), 0);
    assert_eq!(session.list_files(&work.id, true).unwrap().len(), 1);
    assert!(session.delete_file(&file.id).is_err());

    session.restore_file(&file.id).unwrap();
    assert_eq!(session.list_files(&work.id, false).unwrap().len(), 1);

    session.delete_file(&file.id).unwrap();
    session.purge_file(&file.id).unwrap();
    assert!(!dir.join("blobs").join(&file.id).exists());
    assert!(matches!(
        session.read_file(&file.id),
        Err(JidarError::NotFound(_))
    ));
}

#[test]
fn lock_zeroizes_and_invalidates_the_session() {
    let (vault, _phrase, _dir) = create_vault("lock");
    let mut session = vault.unlock("correct horse battery staple").unwrap();
    session
        .create_collection("Personal", "home", "#555555", 0)
        .unwrap();

    session.lock();
    assert!(session.is_locked());
    assert!(matches!(
        session.list_collections(),
        Err(JidarError::Locked)
    ));
    assert!(matches!(
        session.create_collection("X", "x", "#000000", 0),
        Err(JidarError::Locked)
    ));
    assert!(matches!(session.read_file("nope"), Err(JidarError::Locked)));

    // A fresh unlock works; the vault is unaffected by locking.
    let again = vault.unlock("correct horse battery staple").unwrap();
    assert_eq!(again.list_collections().unwrap().len(), 1);
}

#[test]
fn header_tamper_fails_closed() {
    let (vault, _phrase, dir) = create_vault("header-tamper");
    let header = vault.header().unwrap();
    assert!(!header.vault_id.is_empty());

    let path = dir.join("header");
    let mut bytes = fs::read(&path).unwrap();
    let last = bytes.len() - 3;
    bytes[last] ^= 0x01;
    fs::write(&path, bytes).unwrap();

    assert!(vault.unlock("correct horse battery staple").is_err());
}

#[test]
fn vault_not_found_is_reported() {
    let dir = temp_dir("missing");
    let vault = Vault::new(dir.join("nope"));
    assert!(matches!(
        vault.unlock("x"),
        Err(JidarError::VaultNotFound(_))
    ));
}

#[test]
fn tags_attach_to_notes_and_filter_pairs() {
    let (vault, _phrase, _dir) = create_vault("tags");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#222222", 0)
        .unwrap();

    let urgent = session.create_tag(&work.id, "urgent", "#C2453D").unwrap();
    let ideas = session.create_tag(&work.id, "ideas", "#3C8FA8").unwrap();
    let tags = session.list_tags(&work.id).unwrap();
    assert_eq!(tags.len(), 2);
    assert_eq!(tags[0].name, "urgent");

    let a = session.create_note(&work.id, "A", "first").unwrap();
    let b = session.create_note(&work.id, "B", "second").unwrap();
    session.add_note_tag(&a.id, &urgent.id).unwrap();
    session.add_note_tag(&a.id, &ideas.id).unwrap();
    session.add_note_tag(&b.id, &urgent.id).unwrap();

    let mut pairs = session.list_note_tags(&work.id).unwrap();
    pairs.sort();
    assert_eq!(pairs.len(), 3);

    session.remove_note_tag(&a.id, &urgent.id).unwrap();
    assert_eq!(session.list_note_tags(&work.id).unwrap().len(), 2);

    session.delete_tag(&ideas.id).unwrap();
    // Deleting a tag cascades its item_tags rows.
    assert_eq!(session.list_note_tags(&work.id).unwrap().len(), 1);
    assert!(session.delete_tag(&ideas.id).is_err());
}

#[test]
fn secrets_lifecycle_and_reauth_reveal() {
    let (vault, _phrase, dir) = create_vault("secrets");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#222222", 0)
        .unwrap();

    let s = session
        .create_secret(
            &work.id,
            None,
            "api_key",
            "GitHub token",
            "abdul",
            "ghp_secretvalue",
            "https://github.com",
            "personal access token",
            Some(1_900_000_000),
        )
        .unwrap();
    assert_eq!(s.value, "");

    let list = session.list_secrets(&work.id, false).unwrap();
    assert_eq!(list.len(), 1);
    assert_eq!(list[0].value, "");
    assert_eq!(list[0].kind, "api_key");
    assert_eq!(list[0].expiry, Some(1_900_000_000));

    // Reveal requires re-entering the passphrase; wrong passphrase fails closed.
    assert!(matches!(
        session.reveal_secret(&s.id, "not the passphrase"),
        Err(JidarError::InvalidCredentials)
    ));
    assert_eq!(
        session
            .reveal_secret(&s.id, "correct horse battery staple")
            .unwrap(),
        "ghp_secretvalue"
    );

    let updated = session
        .update_secret(
            &s.id,
            None,
            "access_token",
            "GitHub token",
            "abdul",
            "ghp_newvalue",
            "https://github.com",
            "personal access token",
            None,
        )
        .unwrap();
    assert_eq!(updated.kind, "access_token");
    assert_eq!(
        session
            .reveal_secret(&s.id, "correct horse battery staple")
            .unwrap(),
        "ghp_newvalue"
    );
    assert!(matches!(
        session.create_secret(&work.id, None, "bogus_kind", "x", "", "", "", "", None),
        Err(JidarError::Crypto(_))
    ));

    let tag = session.create_tag(&work.id, "dev", "#3C8FA8").unwrap();
    session.add_item_tag("secret", &s.id, &tag.id).unwrap();
    let triples = session.list_item_tags(&work.id).unwrap();
    assert!(triples.contains(&("secret".to_string(), s.id.clone(), tag.id.clone())));
    session.add_favourite(&work.id, "secret", &s.id).unwrap();
    let hits = session.search(&work.id, "GitHub").unwrap();
    assert!(hits
        .iter()
        .any(|h| h.item_type == "secret" && h.item_id == s.id));

    session.delete_secret(&s.id).unwrap();
    assert_eq!(session.list_secrets(&work.id, false).unwrap().len(), 0);
    assert_eq!(session.list_secrets(&work.id, true).unwrap().len(), 1);
    session.restore_secret(&s.id).unwrap();
    assert_eq!(session.list_secrets(&work.id, false).unwrap().len(), 1);
    session.delete_secret(&s.id).unwrap();
    session.purge_secret(&s.id).unwrap();
    assert!(session.list_secrets(&work.id, true).unwrap().is_empty());

    // Neither the value nor the titles are ever stored in plaintext.
    drop(session);
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    for needle in [b"ghp_newvalue".as_slice(), b"GitHub token"] {
        assert!(!db_bytes.windows(needle.len()).any(|w| w == needle));
    }
}

#[test]
fn documents_attachments_search_and_expiry() {
    use jidar_core::DocumentField;
    let (vault, _phrase, dir) = create_vault("documents");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let personal = session
        .create_collection("Personal", "home", "#111111", 0)
        .unwrap();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64;

    let passport = session
        .create_document(
            &personal.id,
            None,
            "passport",
            "Passport",
            "P1234567",
            Some(1_600_000_000),
            Some(now + 20 * 86_400),
            "renew before travel",
            &[DocumentField {
                label: "Country".into(),
                value: "India".into(),
            }],
        )
        .unwrap();
    assert_eq!(passport.category, "passport");
    let listed = session.list_documents(&personal.id, false).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].number, "P1234567");
    assert_eq!(listed[0].custom_fields[0].label, "Country");

    let scan = session
        .import_file(
            &personal.id,
            "passport-scan.png",
            Some("image/png"),
            b"scanbytes",
        )
        .unwrap();
    session
        .attach_document_file(&passport.id, &scan.id)
        .unwrap();
    let listed = session.list_documents(&personal.id, false).unwrap();
    assert_eq!(listed[0].file_ids, vec![scan.id.clone()]);
    session
        .detach_document_file(&passport.id, &scan.id)
        .unwrap();
    session
        .attach_document_file(&passport.id, &scan.id)
        .unwrap();

    assert!(session
        .create_document(&personal.id, None, "bogus", "X", "", None, None, "", &[])
        .is_err());

    let updated = session
        .update_document(
            &passport.id,
            None,
            "passport",
            "Passport (IN)",
            "P7654321",
            None,
            Some(now + 10 * 86_400),
            "n",
            &[],
        )
        .unwrap();
    assert_eq!(updated.number, "P7654321");
    assert!(updated.custom_fields.is_empty());

    let hits = session.search(&personal.id, "Passport").unwrap();
    assert!(hits
        .iter()
        .any(|h| h.item_type == "document" && h.item_id == passport.id));

    session
        .create_secret(
            &personal.id,
            None,
            "api_key",
            "Old API key",
            "",
            "v",
            "",
            "",
            Some(now + 5 * 86_400),
        )
        .unwrap();
    session
        .create_secret(
            &personal.id,
            None,
            "password",
            "No expiry",
            "",
            "v",
            "",
            "",
            None,
        )
        .unwrap();
    let items = session.expiring_items(&personal.id, 30).unwrap();
    assert_eq!(items.len(), 2);
    assert_eq!(items[0].item_type, "secret");
    assert!(items
        .iter()
        .any(|i| i.item_type == "document" && i.days_left >= 9 && i.days_left <= 11));

    session.delete_document(&passport.id).unwrap();
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap().len(),
        0
    );
    session.restore_document(&passport.id).unwrap();
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap().len(),
        1
    );
    session.delete_document(&passport.id).unwrap();
    session.purge_document(&passport.id).unwrap();
    assert!(session
        .list_documents(&personal.id, true)
        .unwrap()
        .is_empty());

    drop(session);
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    for needle in [b"P7654321".as_slice(), b"Passport".as_slice()] {
        assert!(!db_bytes.windows(needle.len()).any(|w| w == needle));
    }
}

#[test]
fn links_are_encrypted_deduplicated_and_searchable() {
    let (vault, _phrase, dir) = create_vault("links");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let personal = session
        .create_collection("Personal", "lock", "#336699", 0)
        .unwrap();

    // Offline save never touches the network and lands in pending status.
    let link = session
        .add_link(
            &personal.id,
            None,
            "https://youtu.be/dQw4w9WgXcQ?si=track&t=42",
            "watch later",
        )
        .unwrap();
    assert_eq!(link.kind, "youtube_video");
    assert_eq!(link.url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ");
    assert_eq!(link.status, "pending");
    assert!(!link.has_thumbnail);
    assert_eq!(link.notes, "watch later");

    // Same video in another URL form is rejected as a duplicate.
    let dup = session.add_link(
        &personal.id,
        None,
        "https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PL9",
        "",
    );
    assert!(matches!(dup, Err(JidarError::Duplicate(_))));

    // A page link normalises tracking parameters away.
    let page = session
        .add_link(
            &personal.id,
            None,
            "HTTPS://Example.com/docs/?utm_source=x&b=2&a=1#top",
            "",
        )
        .unwrap();
    assert_eq!(page.kind, "web_page");
    assert_eq!(page.url, "https://example.com/docs?a=1&b=2");
    assert!(session
        .add_link(&personal.id, None, "ftp://example.com/x", "")
        .is_err());

    // User edits, tags, favourites and search.
    let updated = session
        .update_link(&page.id, None, "Example Docs", "Read this guide")
        .unwrap();
    assert_eq!(updated.title, "Example Docs");
    let tag = session
        .create_tag(&personal.id, "reading", "#336699")
        .unwrap();
    session.add_item_tag("link", &page.id, &tag.id).unwrap();
    assert_eq!(session.list_item_tags(&personal.id).unwrap().len(), 1);
    session
        .add_favourite(&personal.id, "link", &page.id)
        .unwrap();
    let hits = session.search(&personal.id, "Example Docs").unwrap();
    assert!(hits
        .iter()
        .any(|h| h.item_type == "link" && h.item_id == page.id));

    // Settings round-trip.
    assert_eq!(
        session.get_setting("fetch_link_metadata", "true").unwrap(),
        "true"
    );
    session.set_setting("fetch_link_metadata", "false").unwrap();
    assert_eq!(
        session.get_setting("fetch_link_metadata", "true").unwrap(),
        "false"
    );

    // Soft delete, re-add allowed while deleted, restore and purge.
    session.delete_link(&link.id).unwrap();
    assert_eq!(session.list_links(&personal.id, false).unwrap().len(), 1);
    let re_added = session
        .add_link(&personal.id, None, "https://youtu.be/dQw4w9WgXcQ", "")
        .unwrap();
    assert_eq!(re_added.kind, "youtube_video");
    session.restore_link(&link.id).unwrap();
    session.purge_link(&link.id).unwrap();
    session.purge_link(&page.id).unwrap();
    assert!(session.list_links(&personal.id, true).unwrap().len() == 1);

    drop(session);
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    for needle in [
        b"Example Docs".as_slice(),
        b"youtu.be".as_slice(),
        b"example.com".as_slice(),
    ] {
        assert!(!db_bytes.windows(needle.len()).any(|w| w == needle));
    }
}

#[test]
fn global_search_filters_recent_and_smart_folders() {
    use jidar_core::search::SearchFilters;

    let (vault, _phrase, _dir) = create_vault("global");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let work = session.create_collection("Work", "briefcase", "#223344", 0).unwrap();
    let personal = session.create_collection("Personal", "home", "#445566", 1).unwrap();

    let work_note = session.create_note(&work.id, "Quarterly budget report", "numbers").unwrap();
    let personal_note = session.create_note(&personal.id, "Holiday budget ideas", "fun").unwrap();
    session.create_secret(&personal.id, None, "password", "Bank login", "u", "v", "", "", None).unwrap();
    let tag = session.create_tag(&work.id, "finance", "#117733").unwrap();
    session.add_note_tag(&work_note.id, &tag.id).unwrap();
    session.add_favourite(&work.id, "note", &work_note.id).unwrap();

    let all = session.search_global("budget", &SearchFilters::default()).unwrap();
    assert_eq!(all.len(), 2);
    let names: Vec<&str> = all.iter().map(|h| h.collection_name.as_str()).collect();
    assert!(names.contains(&"Work") && names.contains(&"Personal"));

    let only_work = SearchFilters {
        collection_ids: vec![work.id.clone()],
        ..Default::default()
    };
    let hits = session.search_global("budget", &only_work).unwrap();
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].item_id, work_note.id);
    assert_eq!(hits[0].item_type, "note");

    let tagged = SearchFilters { tag_ids: vec![tag.id.clone()], ..Default::default() };
    assert_eq!(session.search_global("budget", &tagged).unwrap().len(), 1);
    assert_eq!(session.search_global("bank", &tagged).unwrap().len(), 0);

    let favs = SearchFilters { favourites_only: true, item_types: vec!["note".into()], ..Default::default() };
    let fav_hits = session.search_global("", &favs).unwrap();
    assert_eq!(fav_hits.len(), 1);
    assert_eq!(fav_hits[0].item_id, work_note.id);

    let future_ts = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
        + 3600;
    let future = SearchFilters { updated_after: Some(future_ts), ..Default::default() };
    assert!(session.search_global("budget", &future).unwrap().is_empty());

    let recent = session.recent_items(3).unwrap();
    assert_eq!(recent.len(), 3);
    assert!(recent.iter().all(|h| !h.collection_name.is_empty()));

    let folder = session
        .create_smart_folder(&work.id, "Budget notes", "budget", &["note".to_string()], &[], 30, false)
        .unwrap();
    assert_eq!(folder.name, "Budget notes");
    assert_eq!(session.list_smart_folders(
&work.id).unwrap().len(), 1);
    let smart_hits = session.run_smart_folder(&folder.id).unwrap();
    assert_eq!(smart_hits.len(), 1);
    assert_eq!(smart_hits[0].item_id, work_note.id);
    assert_ne!(smart_hits[0].item_id, personal_note.id);
    session.delete_smart_folder(&folder.id).unwrap();
    assert!(session.list_smart_folders(&work.id).unwrap().is_empty());
    assert!(session.run_smart_folder(&folder.id).is_err());
}

#[test]
fn api_folders_create_list_rename_move_delete_and_reopen() {
    const PASS: &str = "correct horse battery staple";
    let dir = temp_dir("api-folders");
    let path = dir.join("vault");
    let path = path.to_string_lossy().into_owned();
    Vault::create(&path, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS.to_string()).unwrap();
    let collection = api::create_collection(handle, "Work".into(), "folder".into(), "#3F6B5C".into(), 0).unwrap();

    // The bridge receives an empty parent id for a top-level folder.
    let folder = api::create_folder(handle, collection.id.clone(), String::new(), "Budget".into()).unwrap();
    assert_eq!(folder.collection_id, collection.id);
    assert_eq!(folder.parent_id, "");
    assert_eq!(folder.name, "Budget");
    let listed = api::list_folders(handle, collection.id.clone()).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].id, folder.id);
    assert_eq!(listed[0].name, "Budget");

    let child = api::create_folder(handle, collection.id.clone(), folder.id.clone(), "2026".into()).unwrap();
    assert_eq!(child.parent_id, folder.id);

    let file = api::import_file(handle, collection.id.clone(), "receipt.txt".into(), "text/plain".into(), b"hello".to_vec()).unwrap();
    assert_eq!(file.folder_id, "");
    api::move_file(handle, file.id.clone(), folder.id.clone()).unwrap();
    assert_eq!(api::list_files(handle, collection.id.clone(), false).unwrap()[0].folder_id, folder.id);
    api::move_file(handle, file.id.clone(), String::new()).unwrap();
    assert_eq!(api::list_files(handle, collection.id.clone(), false).unwrap()[0].folder_id, "");

    api::rename_folder(handle, folder.id.clone(), "Spending".into()).unwrap();
    let renamed = api::list_folders(handle, collection.id.clone()).unwrap();
    assert!(renamed.iter().any(|f| f.id == folder.id && f.name == "Spending"));

    api::delete_folder(handle, child.id).unwrap();
    api::lock_vault(handle).unwrap();
    let handle = api::unlock_vault(path, PASS.to_string()).unwrap();
    let reopened = api::list_folders(handle, collection.id.clone()).unwrap();
    assert_eq!(reopened.len(), 1);
    assert_eq!(reopened[0].name, "Spending");
    api::delete_folder(handle, folder.id).unwrap();
    assert!(api::list_folders(handle, collection.id).unwrap().is_empty());
    api::lock_vault(handle).unwrap();
}

#[test]
fn file_thumbnails_are_encrypted_in_the_vault_blob_store() {
    let (vault, _phrase, dir) = create_vault("file-thumbnails");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let collection = session
        .create_collection("Work", "folder", "#3F6B5C", 0)
        .unwrap();
    let file = session
        .import_file(&collection.id, "photo.png", Some("image/png"), b"source image bytes")
        .unwrap();

    assert!(session.read_file_thumbnail(&file.id).unwrap().is_none());

    let thumb = b"tiny-png-thumbnail-marker-0123456789".to_vec();
    session.set_file_thumbnail(&file.id, &thumb).unwrap();
    let stored = session.read_file_thumbnail(&file.id).unwrap().unwrap();
    assert_eq!(stored, thumb);

    let thumb_blob_id = session
        .list_files(&collection.id, false)
        .unwrap()
        .into_iter()
        .find(|f| f.id == file.id)
        .unwrap()
        .thumbnail_blob_id
        .expect("thumbnail blob id recorded");
    assert!(dir.join("blobs").join(&thumb_blob_id).exists());
    for entry in fs::read_dir(dir.join("blobs").join(&thumb_blob_id)).unwrap() {
        let bytes = fs::read(entry.unwrap().path()).unwrap();
        assert!(!bytes.windows(thumb.len()).any(|w| w == thumb.as_slice()));
    }

    // Replacing a thumbnail removes the previous encrypted blob.
    let replacement = b"replacement-thumbnail-marker".to_vec();
    session.set_file_thumbnail(&file.id, &replacement).unwrap();
    assert_eq!(
        session.read_file_thumbnail(&file.id).unwrap().unwrap(),
        replacement
    );
    assert!(!dir.join("blobs").join(&thumb_blob_id).exists());

    // Empty and oversized thumbnails are rejected.
    assert!(session.set_file_thumbnail(&file.id, b"").is_err());
    assert!(session
        .set_file_thumbnail(&file.id, &vec![7u8; 4 * 1024 * 1024 + 1])
        .is_err());

    let new_blob_id = session
        .list_files(&collection.id, false)
        .unwrap()
        .into_iter()
        .find(|f| f.id == file.id)
        .unwrap()
        .thumbnail_blob_id
        .unwrap();
    session.purge_file(&file.id).unwrap();
    assert!(!dir.join("blobs").join(&new_blob_id).exists());
    assert!(!dir.join("blobs").join(&file.id).exists());
}

#[test]
fn api_links_lifecycle_privacy_and_persistence() {
    const PASS: &str = "correct horse battery staple";
    let dir = temp_dir("api-links");
    let path = dir.join("vault");
    let path = path.to_string_lossy().into_owned();
    Vault::create(&path, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS.to_string()).unwrap();
    let collection = api::create_collection(
        handle,
        "Personal".into(),
        "lock".into(),
        "#3F6B5C".into(),
        0,
    )
    .unwrap();

    // Privacy setting is stored before any link can be fetched.
    api::set_setting(
        handle,
        "fetch_link_metadata".into(),
        "false".into(),
    )
    .unwrap();
    assert_eq!(
        api::get_setting(handle, "fetch_link_metadata".into(), "true".into()).unwrap(),
        "false"
    );

    let video = api::add_link(
        handle,
        collection.id.clone(),
        String::new(),
        "https://youtu.be/dQw4w9WgXcQ?si=share".into(),
        "watch later".into(),
    )
    .unwrap();
    assert_eq!(video.kind, "youtube_video");
    assert_eq!(video.url, "https://www.youtube.com/watch?v=dQw4w9WgXcQ");
    assert_eq!(video.status, "pending");
    assert!(!video.has_thumbnail);
    assert_eq!(video.notes, "watch later");

    let duplicate = api::add_link(
        handle,
        collection.id.clone(),
        String::new(),
        "https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1".into(),
        String::new(),
    );
    assert!(duplicate.is_err());

    let page = api::add_link(
        handle,
        collection.id.clone(),
        String::new(),
        "HTTPS://Example.com/guide/?utm_source=x#top".into(),
        String::new(),
    )
    .unwrap();
    assert_eq!(page.kind, "web_page");
    assert_eq!(page.url, "https://example.com/guide");

    let updated = api::update_link(
        handle,
        page.id.clone(),
        String::new(),
        "Jidar guide".into(),
        "read later".into(),
    )
    .unwrap();
    assert_eq!(updated.title, "Jidar guide");
    assert_eq!(updated.notes, "read later");

    let tag = api::create_tag(
        handle,
        collection.id.clone(),
        "watch".into(),
        "#3F6B5C".into(),
    )
    .unwrap();
    api::add_item_tag(
        handle,
        "link".into(),
        page.id.clone(),
        tag.id.clone(),
    )
    .unwrap();
    let pairs = api::list_item_tags(handle, collection.id.clone()).unwrap();
    assert!(pairs
        .iter()
        .any(|t| t.item_type == "link" && t.item_id == page.id && t.tag_id == tag.id));

    api::add_favourite(
        handle,
        collection.id.clone(),
        "link".into(),
        page.id.clone(),
    )
    .unwrap();
    let favourites = api::list_favourites(handle, collection.id.clone()).unwrap();
    assert!(favourites
        .iter()
        .any(|f| f.item_type == "link" && f.item_id == page.id));

    let hits = api::search_global(
        handle,
        "Jidar guide".into(),
        vec!["link".into()],
        vec![collection.id.clone()],
        vec![],
        0,
        0,
        false,
    )
    .unwrap();
    assert!(hits
        .iter()
        .any(|h| h.item_type == "link" && h.item_id == page.id));

    // With fetching disabled, enrichment fails before any network request.
    let blocked = api::enrich_link(handle, page.id.clone());
    assert!(blocked.is_err());
    assert!(blocked
        .unwrap_err()
        .contains("metadata fetching is disabled"));
    let listed = api::list_links(handle, collection.id.clone(), false).unwrap();
    assert_eq!(
        listed.iter().find(|l| l.id == page.id).unwrap().status,
        "pending"
    );

    // With fetching enabled, a missing link still fails before fetching.
    api::set_setting(
        handle,
        "fetch_link_metadata".into(),
        "true".into(),
    )
    .unwrap();
    assert!(api::enrich_link(handle, "missing-link".into()).is_err());

    let thumbnail = api::link_thumbnail(handle, page.id.clone());
    assert!(thumbnail.is_err());
    assert!(thumbnail.unwrap_err().contains("thumbnail"));

    api::delete_link(handle, video.id.clone()).unwrap();
    assert!(api::list_links(handle, collection.id.clone(), false)
        .unwrap()
        .iter()
        .all(|l| l.id != video.id));
    assert!(api::list_links(handle, collection.id.clone(), true)
        .unwrap()
        .iter()
        .any(|l| l.id == video.id && l.deleted_at > 0));
    api::restore_link(handle, video.id.clone()).unwrap();
    assert!(api::list_links(handle, collection.id.clone(), false)
        .unwrap()
        .iter()
        .any(|l| l.id == video.id));

    api::delete_link(handle, page.id.clone()).unwrap();
    api::purge_link(handle, page.id.clone()).unwrap();
    assert!(api::list_links(handle, collection.id.clone(), true)
        .unwrap()
        .iter()
        .all(|l| l.id != page.id));

    api::lock_vault(handle).unwrap();
    let reopened = api::unlock_vault(path, PASS.to_string()).unwrap();
    let links = api::list_links(reopened, collection.id.clone(), false).unwrap();
    assert!(links
        .iter()
        .any(|l| l.id == video.id && l.notes == "watch later"));
    assert_eq!(
        api::get_setting(reopened, "fetch_link_metadata".into(), "true".into()).unwrap(),
        "true"
    );
    assert!(api::list_tags(reopened, collection.id.clone())
        .unwrap()
        .iter()
        .any(|t| t.id == tag.id));
    api::lock_vault(reopened).unwrap();
}

#[test]
fn biometric_wrap_enroll_unlock_and_disable() {
    let (vault, _phrase, _dir) = create_vault("biometric");
    let mut session = vault.unlock("correct horse battery staple").unwrap();
    assert!(!vault.has_biometric().unwrap());
    let secret = session.enroll_biometric().unwrap();
    assert_eq!(secret.len(), 32);
    assert!(vault.has_biometric().unwrap());
    drop(session);

    let bio_session = vault.unlock_with_biometric(&secret).unwrap();
    bio_session.create_collection("Bio", "lock", "#000000", 0).unwrap();
    drop(bio_session);

    assert!(matches!(
        vault.unlock_with_biometric(&[0u8; 32]),
        Err(JidarError::InvalidCredentials)
    ));

    let mut s = vault.unlock("correct horse battery staple").unwrap();
    s.change_passphrase("new passphrase").unwrap();
    drop(s);
    let reopened = vault.unlock("new passphrase").unwrap();
    assert_eq!(reopened.list_collections().unwrap()[0].name, "Bio");
    drop(reopened);
    drop(vault.unlock_with_biometric(&secret).unwrap());

    let mut s = vault.unlock("new passphrase").unwrap();
    s.disable_biometric().unwrap();
    drop(s);
    assert!(!vault.has_biometric().unwrap());
    assert!(vault.unlock_with_biometric(&secret).is_err());
    assert!(vault.unlock("new passphrase").is_ok());
}
