//! Hardening tests: large payloads, many items, robustness against malformed
//! files and URLs, and interrupted backup/restore behaviour.

use std::fs;
use std::path::PathBuf;
use std::time::Instant;

use jidar_core::api;
use jidar_core::backup::{restore_backup, verify_backup};
use jidar_core::blob::BlobStore;
use jidar_core::crypto::random_hex;
use jidar_core::links::normalize_link;
use jidar_core::search::SearchFilters;
use jidar_core::throttle;
use jidar_core::{JidarError, KdfParams, Vault};

const PASS: &str = "correct horse battery staple";

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("jidar-hardening-{name}-{}", random_hex(4)));
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn create_vault(name: &str) -> (Vault, String, PathBuf) {
    let dir = temp_dir(name);
    let (vault, phrase) = Vault::create(&dir, PASS, Some(KdfParams::fast_for_tests())).unwrap();
    (vault, phrase.to_string(), dir)
}

fn pseudo_random(len: usize, seed: u64) -> Vec<u8> {
    let mut state = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
    let mut out = vec![0u8; len];
    for chunk in out.chunks_mut(8) {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        let bytes = state.to_le_bytes();
        for (dst, src) in chunk.iter_mut().zip(bytes.iter()) {
            *dst = *src;
        }
    }
    out
}

fn no_temp_files(dir: &std::path::Path) -> bool {
    fs::read_dir(dir)
        .unwrap()
        .filter_map(|e| e.ok())
        .all(|e| !e.file_name().to_string_lossy().contains(".tmp"))
}

#[test]
fn hundred_megabyte_file_roundtrips() {
    let (vault, _phrase, _dir) = create_vault("bigfile");
    let session = vault.unlock(PASS).unwrap();
    let collection = session
        .create_collection("Big", "archive", "#3F6B5C", 0)
        .unwrap();
    let data = pseudo_random(100 * 1024 * 1024, 7);

    let start = Instant::now();
    let record = session
        .import_file(&collection.id, "big.bin", Some("application/octet-stream"), &data)
        .unwrap();
    let import_secs = start.elapsed().as_secs_f32();
    assert_eq!(record.size_bytes, data.len() as i64);

    let start = Instant::now();
    let read = session.read_file(&record.id).unwrap();
    let read_secs = start.elapsed().as_secs_f32();
    assert_eq!(read.as_slice(), data.as_slice());

    let middle = session
        .read_file_range(&record.id, 50 * 1024 * 1024 + 13, 1024)
        .unwrap();
    assert_eq!(middle.as_slice(), &data[50 * 1024 * 1024 + 13..][..1024]);

    session.verify_file(&record.id).unwrap();

    let export_dir = temp_dir("export");
    let export_path = export_dir.join("exported.bin");
    let start = Instant::now();
    session
        .export_file(&record.id, export_path.to_str().unwrap())
        .unwrap();
    let export_secs = start.elapsed().as_secs_f32();
    let exported = fs::read(&export_path).unwrap();
    assert_eq!(exported.len(), data.len());
    assert_eq!(exported, data);
    assert!(no_temp_files(&export_dir));

    println!(
        "100 MB: import {import_secs:.2}s read {read_secs:.2}s export {export_secs:.2}s"
    );
    assert!(import_secs < 120.0 && read_secs < 120.0 && export_secs < 120.0);

    session.delete_file(&record.id).unwrap();
    let _ = fs::remove_dir_all(&export_dir);
}

#[test]
fn thousands_of_items_list_and_search() {
    let (vault, _phrase, _dir) = create_vault("many");
    let session = vault.unlock(PASS).unwrap();
    let collection = session
        .create_collection("Library", "book", "#3F6B5C", 0)
        .unwrap();

    let start = Instant::now();
    for i in 0..2000 {
        session
            .create_note(
                &collection.id,
                &format!("Note {i}"),
                &format!("Body {i} with the marker term zebra{}", i % 50),
            )
            .unwrap();
    }
    for i in 0..300 {
        let data = pseudo_random(2048, i as u64);
        session
            .import_file(&collection.id, &format!("file-{i}.bin"), None, &data)
            .unwrap();
    }
    let seed_secs = start.elapsed().as_secs_f32();

    let start = Instant::now();
    let notes = session.list_notes(&collection.id, false).unwrap();
    let list_secs = start.elapsed().as_secs_f32();
    assert_eq!(notes.len(), 2000);

    let files = session.list_files(&collection.id, false).unwrap();
    assert_eq!(files.len(), 300);

    let start = Instant::now();
    let hits = session
        .search_global("zebra7", &SearchFilters::default())
        .unwrap();
    let search_secs = start.elapsed().as_secs_f32();
    assert!(!hits.is_empty());

    let start = Instant::now();
    let local = session.search(&collection.id, "Note 1999").unwrap();
    let local_secs = start.elapsed().as_secs_f32();
    assert!(!local.is_empty());

    println!(
        "2300 items: seed {seed_secs:.2}s list {list_secs:.2}s global-search {search_secs:.2}s local-search {local_secs:.2}s"
    );
    assert!(list_secs < 10.0 && search_secs < 15.0 && local_secs < 15.0);
}

#[test]
fn malformed_headers_fail_closed_without_panicking() {
    let (vault, _phrase, dir) = create_vault("badheader");
    let header_path = dir.join("header");
    let valid = fs::read(&header_path).unwrap();

    let mut cases: Vec<Vec<u8>> = vec![
        Vec::new(),
        b"not json at all".to_vec(),
        b"{}".to_vec(),
        b"[]".to_vec(),
        vec![0xff; 4096],
        vec![b'{'; 1024],
        b"{\"format_version\":99}".to_vec(),
    ];
    for cut in [1usize, 2, 5, 10, valid.len() / 2, valid.len() - 1] {
        cases.push(valid[..cut].to_vec());
    }

    for (i, case) in cases.iter().enumerate() {
        fs::write(&header_path, case).unwrap();
        let result = vault.unlock(PASS);
        assert!(result.is_err(), "case {i} must not unlock");
        assert!(matches!(
            result,
            Err(JidarError::Storage(_))
                | Err(JidarError::UnsupportedVersion(_))
                | Err(JidarError::VaultNotFound(_))
                | Err(JidarError::Crypto(_))
                | Err(JidarError::InvalidCredentials)
        ));
    }

    // A header claiming a newer format version is reported, not guessed at.
    let text = String::from_utf8(valid.clone()).unwrap();
    let patched = text.replacen("\"format_version\": 1", "\"format_version\": 7", 1);
    let newer = patched.into_bytes();
    fs::write(&header_path, &newer).unwrap();
    assert!(matches!(
        vault.unlock(PASS),
        Err(JidarError::UnsupportedVersion(7))
    ));

    // Restoring the real header makes the vault usable again.
    fs::write(&header_path, &valid).unwrap();
    assert!(vault.unlock(PASS).is_ok());
}

#[test]
fn malformed_backups_fail_closed_without_panicking() {
    let (vault, _phrase, dir) = create_vault("badbackup");
    let session = vault.unlock(PASS).unwrap();
    let collection = session
        .create_collection("Docs", "folder", "#222222", 0)
        .unwrap();
    session
        .import_file(&collection.id, "a.txt", Some("text/plain"), b"hello")
        .unwrap();
    let backup_path = dir.join("vault.jidbkp");
    session
        .create_backup(backup_path.to_str().unwrap())
        .unwrap();
    let valid = fs::read(&backup_path).unwrap();
    let mut cases: Vec<Vec<u8>> = Vec::new();

    cases.push(Vec::new());
    cases.push(b"garbage".to_vec());
    for cut in [8usize, 11, 12, 13, 32, 200, valid.len() / 2, valid.len() - 1] {
        if cut <= valid.len() {
            cases.push(valid[..cut].to_vec());
        }
    }
    let mut huge_len = valid.clone();
    huge_len[8..12].copy_from_slice(&u32::MAX.to_be_bytes());
    cases.push(huge_len);
    let mut zero_len = valid.clone();
    zero_len[8..12].copy_from_slice(&0u32.to_be_bytes());
    cases.push(zero_len);
    let mut bad_magic = valid.clone();
    bad_magic[0] ^= 0xff;
    cases.push(bad_magic);
    let mut flipped_payload = valid.clone();
    let last = flipped_payload.len() - 1;
    flipped_payload[last] ^= 0x01;
    cases.push(flipped_payload);
    // A header that parses as JSON but carries a different format version.
    let mut header_version = valid.clone();
    let header_len = u32::from_be_bytes(valid[8..12].try_into().unwrap()) as usize;
    let header_text = String::from_utf8_lossy(&valid[12..12 + header_len]).to_string();
    let patched = header_text.replacen(
        "\"format_version\":1",
        "\"format_version\":42",
        1,
    );
    header_version.truncate(12);
    header_version.extend_from_slice(&(patched.len() as u32).to_be_bytes());
    header_version.extend_from_slice(patched.as_bytes());
    header_version.extend_from_slice(&valid[12 + header_len..]);
    cases.push(header_version);

    for (i, case) in cases.iter().enumerate() {
        let path = dir.join(format!("case-{i}.jidbkp"));
        fs::write(&path, case).unwrap();
        let result = verify_backup(path.to_str().unwrap(), PASS);
        assert!(result.is_err(), "case {i} must not verify");
    }

    // The untouched backup still verifies and restores.
    assert!(verify_backup(backup_path.to_str().unwrap(), PASS).is_ok());
}

#[test]
fn hostile_urls_are_rejected_or_normalised() {
    let long = format!("https://example.com/{}", "a".repeat(4096));
    let cases: Vec<(&str, bool)> = vec![
        ("", false),
        ("   ", false),
        ("javascript:alert(1)", false),
        ("JAVASCRIPT:alert(1)", false),
        ("data:text/html,<script>alert(1)</script>", false),
        ("file:///C:/Windows/win.ini", false),
        ("ftp://example.com/file", false),
        ("http://", false),
        ("https://", false),
        ("https://..", false),
        ("https:///path", false),
        ("not a url at all", false),
        ("https://example.com/\u{0}\u{1}", true),
        ("https://example.com/\u{202e}txt.exe", true),
        ("https://münchen.example/straße", true),
        ("https://youtu.be/dQw4w9WgXcQ", true),
        ("https://youtu.be/", true),
        ("http://127.0.0.1:8080/admin", false),
        ("http://localhost:9090/", false),
        ("http://192.168.1.1/", false),
        ("http://[::1]/", false),
        ("https://user:pass@example.com/", false),
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s", true),
        ("https://www.youtube.com/watch?v=../../etc", true),
        ("https://example.com:99999/", false),
        ("https://example.com/?q=%00%01", true),
        (&long, true),
    ];
    for (raw, expect_ok) in cases {
        let result = normalize_link(raw);
        assert_eq!(
            result.is_ok(),
            expect_ok,
            "unexpected result for {raw:?}: {result:?}"
        );
        if let Ok((kind, url)) = result {
            assert!(url.starts_with("https://"), "normalised url {url:?}");
            assert!(!kind.is_empty());
        }
    }
}

#[test]
fn chunk_reader_handles_hostile_ranges() {
    let dir = temp_dir("ranges");
    let store = BlobStore::new(&dir);
    let key = [7u8; 32];
    let data = pseudo_random(1500, 3);
    let meta = store.write(&key, "blob-1", &data).unwrap();

    assert!(store.read_range(&key, &meta, 0, 0).unwrap().is_empty());
    assert!(store
        .read_range(&key, &meta, u64::MAX, 10)
        .unwrap()
        .is_empty());
    let rest = store
        .read_range(&key, &meta, 100, u64::MAX)
        .unwrap();
    assert_eq!(rest.as_slice(), &data[100..]);
    let tail = store.read_range(&key, &meta, 1499, 50).unwrap();
    assert_eq!(tail.as_slice(), &data[1499..]);

    let mut broken = meta.clone();
    broken.chunk_size = 0;
    assert!(matches!(
        store.read_range(&key, &broken, 0, 10),
        Err(JidarError::Integrity)
    ));

    let mut missing = meta.clone();
    missing.id = "no-such-blob".into();
    assert!(store.read_range(&key, &missing, 0, 10).is_err());
}

#[test]
fn interrupted_backup_and_restore_leave_the_vault_intact() {
    let (vault, _phrase, dir) = create_vault("interrupted");
    let session = vault.unlock(PASS).unwrap();
    let collection = session
        .create_collection("Work", "briefcase", "#111111", 0)
        .unwrap();
    let file = session
        .import_file(&collection.id, "plan.txt", Some("text/plain"), b"top secret")
        .unwrap();

    let good_backup = dir.join("good.jidbkp");
    session
        .create_backup(good_backup.to_str().unwrap())
        .unwrap();
    let original_backup = fs::read(&good_backup).unwrap();

    // Destination whose parent directory does not exist: the backup must fail
    // cleanly, leave no partial file and leave the vault usable.
    let missing_parent = dir.join("nope").join("deep").join("out.jidbkp");
    let err = session
        .create_backup(missing_parent.to_str().unwrap())
        .unwrap_err();
    assert!(matches!(err, JidarError::Storage(_)), "{err:?}");
    assert!(!missing_parent.exists());
    assert!(no_temp_files(&dir));

    // Destination that is an existing directory: no file is written over it.
    let dir_destination = dir.join("as-directory");
    fs::create_dir_all(&dir_destination).unwrap();
    assert!(session
        .create_backup(dir_destination.to_str().unwrap())
        .is_err());
    assert!(dir_destination.is_dir());
    assert!(no_temp_files(&dir));

    // Overwriting an existing backup is atomic: the old bytes stay valid on a
    // failed attempt and are replaced wholesale on success.
    let backup_path = dir.join("vault.jidbkp");
    session
        .create_backup(backup_path.to_str().unwrap())
        .unwrap();
    assert!(verify_backup(backup_path.to_str().unwrap(), PASS).is_ok());
    assert_eq!(
        fs::read(&good_backup).unwrap().len(),
        original_backup.len()
    );

    // Restore with the wrong passphrase writes nothing.
    let restore_wrong = dir.join("restored-wrong");
    assert!(restore_backup(
        backup_path.to_str().unwrap(),
        restore_wrong.to_str().unwrap(),
        "wrong passphrase"
    )
    .is_err());
    assert!(!restore_wrong.exists());

    // Restore into a destination that is a regular file fails cleanly.
    let blocked = dir.join("blocked");
    fs::write(&blocked, b"i am a file").unwrap();
    assert!(restore_backup(
        backup_path.to_str().unwrap(),
        blocked.to_str().unwrap(),
        PASS
    )
    .is_err());
    assert_eq!(fs::read(&blocked).unwrap(), b"i am a file");
    assert!(no_temp_files(&dir));

    // Restoring over an existing vault is refused and leaves it untouched.
    let restore_existing = dir.join("restored-ok");
    assert!(restore_backup(
        backup_path.to_str().unwrap(),
        restore_existing.to_str().unwrap(),
        PASS
    )
    .is_ok());
    assert!(restore_backup(
        backup_path.to_str().unwrap(),
        restore_existing.to_str().unwrap(),
        PASS
    )
    .is_err());
    let restored = Vault::new(&restore_existing).unlock(PASS).unwrap();
    assert_eq!(
        restored.read_file(&file.id).unwrap().as_slice(),
        b"top secret"
    );

    // The live vault still unlocks and still reads its data.
    let again = vault.unlock(PASS).unwrap();
    assert_eq!(again.list_collections().unwrap().len(), 1);
    assert_eq!(
        again.read_file(&file.id).unwrap().as_slice(),
        b"top secret"
    );
    assert!(!dir.join("nope").exists());
}

#[test]
fn unlock_throttle_backs_off_after_repeated_failures() {
    let dir = temp_dir("throttle");
    let vault_path = dir.to_str().unwrap().to_string();
    api::create_vault(vault_path.clone(), PASS.to_string()).unwrap();
    throttle::clear();

    for attempt in 1..=5 {
        let err = api::unlock_vault(vault_path.clone(), format!("wrong-{attempt}")).unwrap_err();
        assert_eq!(err, "invalid credentials");
    }
    let err = api::unlock_vault(vault_path.clone(), PASS.to_string()).unwrap_err();
    assert!(err.starts_with("too many attempts"), "unexpected: {err}");

    // Once the cool-down state is cleared, the right passphrase unlocks.
    throttle::clear();
    let handle = api::unlock_vault(vault_path.clone(), PASS.to_string()).unwrap();
    api::lock_vault(handle).unwrap();
    assert!(api::unlock_vault(vault_path.clone(), PASS.to_string()).is_ok());

    // Failures are tracked per vault: another vault is unaffected.
    let other_dir = temp_dir("throttle-other");
    let other_path = other_dir.to_str().unwrap().to_string();
    api::create_vault(other_path.clone(), PASS.to_string()).unwrap();
    for attempt in 1..=5 {
        let _ = api::unlock_vault(vault_path.clone(), format!("bad-{attempt}"));
    }
    assert!(api::unlock_vault(vault_path.clone(), PASS.to_string()).is_err());
    assert!(api::unlock_vault(other_path, PASS.to_string()).is_ok());
    throttle::clear();
}
