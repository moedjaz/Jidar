use std::fs;
use std::path::PathBuf;

use jidar_core::crypto::random_hex;
use jidar_core::documents::DocumentField;
use jidar_core::{JidarError, KdfParams, Vault};

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-move-tests-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn create_vault(name: &str) -> (Vault, PathBuf) {
    let dir = temp_dir(name);
    let (vault, _phrase) = Vault::create(
        &dir,
        "correct horse battery staple",
        Some(KdfParams::fast_for_tests()),
    )
    .unwrap();
    (vault, dir)
}

#[test]
fn moves_items_between_collections_and_rewraps_file_keys() {
    let (vault, _dir) = create_vault("move-all");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let default = session
        .create_collection("Personal", "home", "#3F6B5C", 0)
        .unwrap();
    let custom = session
        .create_collection("University", "book", "#5C6BC0", 1)
        .unwrap();

    let payload = vec![7u8; 1024 * 1024 + 33];
    let file = session
        .import_file(&default.id, "syllabus.pdf", Some("application/pdf"), &payload)
        .unwrap();
    let note = session
        .create_note(&default.id, "Lecture notes", "week one")
        .unwrap();
    let tag = session
        .create_tag(&default.id, "urgent", "#C2453D")
        .unwrap();
    session.add_item_tag("note", &note.id, &tag.id).unwrap();
    session.add_favourite(&default.id, "note", &note.id).unwrap();
    let document = session
        .create_document(
            &default.id,
            None,
            "id_card",
            "Student ID",
            "S-123",
            None,
            None,
            "",
            &[DocumentField {
                label: "University".into(),
                value: "State".into(),
            }],
        )
        .unwrap();
    session
        .attach_document_file(&document.id, &file.id)
        .unwrap();
    session
        .add_favourite(&default.id, "document", &document.id)
        .unwrap();
    let secret = session
        .create_secret(
            &default.id,
            None,
            "password",
            "Library",
            "student",
            "s3cret",
            "https://library.example",
            "",
            None,
        )
        .unwrap();
    let link = session
        .add_link(
            &default.id,
            None,
            "https://example.com/course",
            "week one",
        )
        .unwrap();

    session.move_item("file", &file.id, &custom.id).unwrap();
    session.move_item("note", &note.id, &custom.id).unwrap();
    session
        .move_item("document", &document.id, &custom.id)
        .unwrap();
    session
        .move_item("secret", &secret.id, &custom.id)
        .unwrap();
    session.move_item("link", &link.id, &custom.id).unwrap();

    // Nothing is duplicated or left behind in the source collection.
    assert!(session.list_files(&default.id, true).unwrap().is_empty());
    assert!(session.list_notes(&default.id, true).unwrap().is_empty());
    assert!(session
        .list_documents(&default.id, true)
        .unwrap()
        .is_empty());
    assert!(session.list_secrets(&default.id, true).unwrap().is_empty());
    assert!(session.list_links(&default.id, true).unwrap().is_empty());

    // Everything is readable and intact in the destination collection.
    let moved_file = &session.list_files(&custom.id, false).unwrap()[0];
    assert_eq!(moved_file.name, "syllabus.pdf");
    assert_eq!(moved_file.collection_id, custom.id);
    assert_eq!(session.read_file(&file.id).unwrap().as_slice(), &payload[..]);
    session.verify_file(&file.id).unwrap();
    let moved_note = &session.list_notes(&custom.id, false).unwrap()[0];
    assert_eq!(moved_note.title, "Lecture notes");
    assert_eq!(moved_note.body, "week one");
    let moved_doc = &session.list_documents(&custom.id, false).unwrap()[0];
    assert_eq!(moved_doc.title, "Student ID");
    assert_eq!(moved_doc.custom_fields[0].value, "State");
    assert!(moved_doc.file_ids.is_empty());
    let moved_secret = &session.list_secrets(&custom.id, false).unwrap()[0];
    assert_eq!(moved_secret.title, "Library");
    assert_eq!(
        session
            .reveal_secret(&secret.id, "correct horse battery staple")
            .unwrap(),
        "s3cret"
    );
    let moved_link = &session.list_links(&custom.id, false).unwrap()[0];
    assert_eq!(moved_link.url, "https://example.com/course");

    // Favourites follow the item; collection-scoped tags and scan links detach.
    let mut favs = session.list_favourites(&custom.id).unwrap();
    favs.sort();
    let mut expected_favs = vec![
        ("document".to_string(), document.id.clone()),
        ("note".to_string(), note.id.clone()),
    ];
    expected_favs.sort();
    assert_eq!(favs, expected_favs);
    assert!(session
        .list_favourites(&default.id)
        .unwrap()
        .iter()
        .all(|(kind, _)| kind != "note" && kind != "document"));
    assert!(session
        .list_item_tags(&default.id)
        .unwrap()
        .iter()
        .all(|(kind, id, _)| !(kind == "note" && id == &note.id)));
    assert!(session
        .list_item_tags(&custom.id)
        .unwrap()
        .iter()
        .all(|(kind, id, _)| !(kind == "note" && id == &note.id)));

    // Full-text search follows the item to its new collection.
    assert!(session.search(&default.id, "Lecture").unwrap().is_empty());
    assert_eq!(
        session.search(&custom.id, "Lecture").unwrap()[0].title,
        "Lecture notes"
    );
    assert_eq!(
        session.search(&custom.id, "library").unwrap()[0].title,
        "Library"
    );
    assert_eq!(
        session.search(&custom.id, "syllabus").unwrap()[0].title,
        "syllabus.pdf"
    );

    // Moving again between custom collections works and a same-collection move is a no-op.
    let work = session
        .create_collection("Work", "briefcase", "#5C6BC0", 2)
        .unwrap();
    session.move_item("file", &file.id, &work.id).unwrap();
    assert_eq!(session.read_file(&file.id).unwrap().as_slice(), &payload[..]);
    session.move_item("file", &file.id, &work.id).unwrap();
    assert_eq!(session.list_files(&work.id, false).unwrap().len(), 1);
    assert!(session.list_files(&custom.id, false).unwrap().is_empty());

    // A duplicate link in the destination collection blocks the move.
    session
        .add_link(&work.id, None, "https://example.com/course", "")
        .unwrap();
    assert!(matches!(
        session.move_item("link", &link.id, &work.id),
        Err(JidarError::Duplicate(_))
    ));
    assert_eq!(session.list_links(&custom.id, false).unwrap().len(), 1);
}

#[test]
fn moving_a_missing_item_fails_without_changing_collections() {
    let (vault, _dir) = create_vault("move-missing");
    let session = vault.unlock("correct horse battery staple").unwrap();
    let a = session
        .create_collection("A", "folder", "#111111", 0)
        .unwrap();
    let b = session
        .create_collection("B", "folder", "#222222", 1)
        .unwrap();
    assert!(matches!(
        session.move_item("note", "missing", &b.id),
        Err(JidarError::NotFound(_))
    ));
    assert!(matches!(
        session.move_item("bogus", "x", &b.id),
        Err(JidarError::NotFound(_))
    ));
    assert!(matches!(
        session.move_item("note", "x", &a.id),
        Err(JidarError::NotFound(_))
    ));
}
