use std::fs;
use std::path::PathBuf;

use jidar_core::api;
use jidar_core::crypto::random_hex;
use jidar_core::search::SearchFilters;
use jidar_core::{KdfParams, Vault};

const PASS: &str = "correct horse battery staple";

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-doc-images-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn create_vault(name: &str) -> (Vault, PathBuf) {
    let dir = temp_dir(name);
    let (vault, _phrase) = Vault::create(&dir, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    (vault, dir)
}

fn blob_dirs(dir: &std::path::Path) -> Vec<String> {
    let blobs = dir.join("blobs");
    let mut names = Vec::new();
    if let Ok(entries) = fs::read_dir(blobs) {
        for entry in entries.flatten() {
            if entry.path().is_dir() {
                names.push(entry.file_name().to_string_lossy().into_owned());
            }
        }
    }
    names.sort();
    names
}

#[test]
fn document_images_are_owned_single_storage_with_consistent_views() {
    let (vault, dir) = create_vault("owned");
    let session = vault.unlock(PASS).unwrap();
    let personal = session
        .create_collection("Personal", "home", "#3F6B5C", 0)
        .unwrap();
    let work = session
        .create_collection("Work", "briefcase", "#5C6BC0", 1)
        .unwrap();
    let doc = session
        .create_document(
            &personal.id,
            None,
            "id_card",
            "Student card",
            "S-1",
            None,
            None,
            "",
            &[],
        )
        .unwrap();

    let front_bytes = b"front-image-bytes-unique-marker".to_vec();
    let back_bytes = b"back-image-bytes-unique-marker".to_vec();
    let front = session
        .import_document_image(&doc.id, "front.png", Some("image/png"), &front_bytes)
        .unwrap();
    let back = session
        .import_document_image(&doc.id, "back.jpg", Some("image/jpeg"), &back_bytes)
        .unwrap();

    // One encrypted blob per image, linked to the document; no duplicate copy.
    let listed = session.list_documents(&personal.id, false).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].attachments.len(), 2);
    assert_eq!(listed[0].attachments[0].id, front.id);
    assert_eq!(listed[0].attachments[0].name, "front.png");
    assert_eq!(
        listed[0].attachments[0].mime_type.as_deref(),
        Some("image/png")
    );
    assert_eq!(listed[0].attachments[1].name, "back.jpg");
    assert_eq!(listed[0].file_ids, vec![front.id.clone(), back.id.clone()]);
    assert_eq!(blob_dirs(&dir).len(), 2);
    assert_eq!(&session.read_file(&front.id).unwrap()[..], &front_bytes[..]);
    assert_eq!(&session.read_file(&back.id).unwrap()[..], &back_bytes[..]);
    session.verify_file(&front.id).unwrap();

    // Document-owned images stay out of Files views, search and recent files.
    assert!(session.list_files(&personal.id, false).unwrap().is_empty());
    assert!(session.list_files(&personal.id, true).unwrap().is_empty());
    let basic = session.search(&personal.id, "front").unwrap();
    assert_eq!(basic.len(), 1);
    assert_eq!(basic[0].item_type, "document");
    assert_eq!(basic[0].item_id, doc.id);
    let global = session
        .search_global("front", &SearchFilters::default())
        .unwrap();
    assert_eq!(global.len(), 1);
    assert_eq!(global[0].item_type, "document");
    let recent = session.recent_items(20).unwrap();
    assert!(recent.iter().all(|h| h.item_type != "file"));

    // Encryption at rest: neither names nor content appear in the database or blobs.
    let db_bytes = fs::read(dir.join("vault.db")).unwrap();
    for needle in [
        b"front.png".as_slice(),
        b"back.jpg".as_slice(),
        b"front-image-bytes-unique-marker".as_slice(),
    ] {
        assert!(!db_bytes.windows(needle.len()).any(|w| w == needle));
    }
    for blob in blob_dirs(&dir) {
        for entry in fs::read_dir(dir.join("blobs").join(&blob)).unwrap().flatten() {
            let bytes = fs::read(entry.path()).unwrap();
            assert!(!bytes
                .windows(b"front-image-bytes-unique-marker".len())
                .any(|w| w == b"front-image-bytes-unique-marker"));
        }
    }

    // Legacy attach path links an existing file; detaching releases it back to Files.
    let loose = session
        .import_file(&personal.id, "loose.png", Some("image/png"), b"loose")
        .unwrap();
    assert_eq!(session.list_files(&personal.id, false).unwrap().len(), 1);
    session.attach_document_file(&doc.id, &loose.id).unwrap();
    assert!(session.list_files(&personal.id, false).unwrap().is_empty());
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap()[0]
            .attachments
            .len(),
        3
    );
    session.detach_document_file(&doc.id, &loose.id).unwrap();
    let loose_list = session.list_files(&personal.id, false).unwrap();
    assert_eq!(loose_list.len(), 1);
    assert_eq!(loose_list[0].id, loose.id);
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap()[0]
            .attachments
            .len(),
        2
    );
    session.attach_document_file(&doc.id, &loose.id).unwrap();

    // Deleting an image from the document sends it to Trash and restore returns it.
    session.delete_file(&back.id).unwrap();
    let active = session.list_documents(&personal.id, false).unwrap();
    assert_eq!(active[0].attachments.len(), 2);
    assert!(session
        .list_files(&personal.id, true)
        .unwrap()
        .iter()
        .any(|f| f.id == back.id && f.deleted_at.is_some()));
    session.restore_file(&back.id).unwrap();
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap()[0]
            .attachments
            .len(),
        3
    );

    // Purging an image removes its blob and its indexed name from the document.
    session.delete_file(&front.id).unwrap();
    session.purge_file(&front.id).unwrap();
    assert!(!dir.join("blobs").join(&front.id).exists());
    assert_eq!(
        session.list_documents(&personal.id, false).unwrap()[0]
            .attachments
            .len(),
        2
    );
    assert!(session.search(&personal.id, "front").unwrap().is_empty());

    // Soft-deleting the document keeps the images for restore.
    session.delete_document(&doc.id).unwrap();
    assert!(session.list_documents(&personal.id, false).unwrap().is_empty());
    session.restore_document(&doc.id).unwrap();
    let restored = session.list_documents(&personal.id, false).unwrap();
    assert_eq!(restored.len(), 1);
    assert_eq!(restored[0].attachments.len(), 2);

    // Moving the document moves its owned images, key re-wrapped, data readable.
    session.move_item("document", &doc.id, &work.id).unwrap();
    let moved = session.list_documents(&work.id, false).unwrap();
    assert_eq!(moved.len(), 1);
    assert_eq!(moved[0].attachments.len(), 2);
    assert!(session.list_files(&work.id, false).unwrap().is_empty());
    assert_eq!(&session.read_file(&back.id).unwrap()[..], &back_bytes[..]);
    assert_eq!(
        &session.read_file(&loose.id).unwrap()[..],
        b"loose"
    );

    // Purging the document purges its exclusively owned images and blobs.
    let owned_ids: Vec<String> = moved[0]
        .attachments
        .iter()
        .map(|a| a.id.clone())
        .collect();
    assert_eq!(owned_ids.len(), 2);
    session.purge_document(&doc.id).unwrap();
    assert!(session.list_documents(&work.id, true).unwrap().is_empty());
    assert!(session.list_files(&work.id, true).unwrap().is_empty());
    for id in owned_ids {
        assert!(!dir.join("blobs").join(&id).exists());
    }
    assert!(blob_dirs(&dir).is_empty());
}

#[test]
fn bridge_api_imports_lists_detaches_and_deletes_document_images() {
    let dir = temp_dir("bridge");
    let vault_path = dir.join("vault");
    let path = vault_path.to_string_lossy().into_owned();
    api::create_vault(path.clone(), PASS.into()).unwrap();
    let handle = api::unlock_vault(path.clone(), PASS.into()).unwrap();
    let collection =
        api::create_collection(handle, "Personal".into(), "home".into(), "#3F6B5C".into(), 0)
            .unwrap();
    let doc = api::create_document(
        handle,
        collection.id.clone(),
        String::new(),
        "passport".into(),
        "Passport".into(),
        "P1".into(),
        0,
        0,
        String::new(),
        Vec::new(),
    )
    .unwrap();

    let first = api::import_document_image(
        handle,
        doc.id.clone(),
        "front.png".into(),
        "image/png".into(),
        b"front".to_vec(),
    )
    .unwrap();
    let second = api::import_document_image(
        handle,
        doc.id.clone(),
        "back.png".into(),
        "image/png".into(),
        b"back".to_vec(),
    )
    .unwrap();
    assert_eq!(api::list_files(handle, collection.id.clone(), false).unwrap().len(), 0);
    let listed = api::list_documents(handle, collection.id.clone(), false).unwrap();
    assert_eq!(listed[0].attachments.len(), 2);
    assert_eq!(listed[0].attachments[0].name, "front.png");
    assert_eq!(api::read_file(handle, first.id.clone()).unwrap(), b"front");
    assert_eq!(api::read_file(handle, second.id.clone()).unwrap(), b"back");

    api::detach_document_file(handle, doc.id.clone(), first.id.clone()).unwrap();
    assert_eq!(api::list_files(handle, collection.id.clone(), false).unwrap().len(), 1);
    assert_eq!(
        api::list_documents(handle, collection.id.clone(), false).unwrap()[0]
            .attachments
            .len(),
        1
    );
    api::delete_file(handle, second.id.clone()).unwrap();
    assert_eq!(
        api::list_documents(handle, collection.id.clone(), false).unwrap()[0]
            .attachments
            .len(),
        0
    );
    api::purge_document(handle, doc.id.clone()).unwrap();
    api::lock_vault(handle).unwrap();

    let handle = api::unlock_vault(path, PASS.into()).unwrap();
    // The detached image is still a normal file after the document is purged.
    let files = api::list_files(handle, collection.id.clone(), false).unwrap();
    assert_eq!(files.len(), 1);
    assert_eq!(files[0].name, "front.png");
    api::lock_vault(handle).unwrap();
}
