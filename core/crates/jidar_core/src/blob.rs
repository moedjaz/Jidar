use std::fs;
use std::path::{Path, PathBuf};

use zeroize::Zeroizing;

use crate::crypto::{aead_decrypt, aead_encrypt, blake3_keyed, KEY_LEN};
use crate::error::{JidarError, Result};

pub const CHUNK_SIZE: usize = 1024 * 1024;
pub const BLOB_FORMAT_VERSION: u8 = 1;

/// Plaintext metadata describing an encrypted blob.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BlobMeta {
    pub id: String,
    pub chunk_count: u64,
    pub chunk_size: usize,
    pub plaintext_len: u64,
    /// Keyed BLAKE3 over the plaintext.
    pub hash: [u8; 32],
}

/// Chunked, authenticated file encryption in `blobs/<id>/<index>.chunk`.
pub struct BlobStore {
    root: PathBuf,
}

impl BlobStore {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        Self { root: root.into() }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    fn blob_dir(&self, id: &str) -> PathBuf {
        self.root.join(id)
    }

    fn chunk_path(&self, id: &str, index: u64) -> PathBuf {
        self.blob_dir(id).join(format!("{index:08}.chunk"))
    }

    /// Encrypts `data` under `key` into a fresh blob with the given random id.
    pub fn write(&self, key: &[u8; KEY_LEN], id: &str, data: &[u8]) -> Result<BlobMeta> {
        let chunk_count = if data.is_empty() {
            1
        } else {
            data.len().div_ceil(CHUNK_SIZE) as u64
        };
        let dir = self.blob_dir(id);
        fs::create_dir_all(&dir)
            .map_err(|e| crate::error::io_error("cannot create blob directory", &dir, &e))?;

        for index in 0..chunk_count {
            let start = index as usize * CHUNK_SIZE;
            let end = ((index as usize + 1) * CHUNK_SIZE).min(data.len());
            let chunk = if start < data.len() {
                &data[start..end]
            } else {
                &[]
            };
            let final_chunk = index + 1 == chunk_count;
            let aad = chunk_aad(id, index, chunk_count, final_chunk);
            let ct = aead_encrypt(key, &aad, chunk)?;
            let path = self.chunk_path(id, index);
            crate::fsutil::write_atomic(&path, &ct, "cannot write chunk")?;
        }

        Ok(BlobMeta {
            id: id.to_string(),
            chunk_count,
            chunk_size: CHUNK_SIZE,
            plaintext_len: data.len() as u64,
            hash: blake3_keyed(key, data),
        })
    }

    fn read_chunk(
        &self,
        key: &[u8; KEY_LEN],
        meta: &BlobMeta,
        index: u64,
    ) -> Result<Zeroizing<Vec<u8>>> {
        let path = self.chunk_path(&meta.id, index);
        let ct = fs::read(&path).map_err(|_| JidarError::Integrity)?;
        let aad = chunk_aad(
            &meta.id,
            index,
            meta.chunk_count,
            index + 1 == meta.chunk_count,
        );
        aead_decrypt(key, &aad, &ct)
    }

    /// Decrypts the whole blob and verifies its keyed BLAKE3 digest.
    pub fn read(&self, key: &[u8; KEY_LEN], meta: &BlobMeta) -> Result<Zeroizing<Vec<u8>>> {
        let mut out = Zeroizing::new(Vec::with_capacity(meta.plaintext_len as usize));
        for index in 0..meta.chunk_count {
            let pt = self.read_chunk(key, meta, index)?;
            out.extend_from_slice(&pt);
        }
        if out.len() as u64 != meta.plaintext_len {
            return Err(JidarError::Integrity);
        }
        if blake3_keyed(key, &out) != meta.hash {
            return Err(JidarError::Integrity);
        }
        Ok(out)
    }

    /// Decrypts only the chunks overlapping `[offset, offset + len)` for previews.
    pub fn read_range(
        &self,
        key: &[u8; KEY_LEN],
        meta: &BlobMeta,
        offset: u64,
        len: u64,
    ) -> Result<Zeroizing<Vec<u8>>> {
        if offset >= meta.plaintext_len || len == 0 {
            return Ok(Zeroizing::new(Vec::new()));
        }
        if meta.chunk_size == 0 {
            return Err(JidarError::Integrity);
        }
        let end = offset.saturating_add(len).min(meta.plaintext_len);
        let chunk_size = meta.chunk_size as u64;
        let first = offset / chunk_size;
        let last = (end - 1) / chunk_size;
        let mut out = Zeroizing::new(Vec::with_capacity((end - offset) as usize));
        for index in first..=last {
            let pt = self.read_chunk(key, meta, index)?;
            let chunk_start = index * chunk_size;
            let from = offset.saturating_sub(chunk_start) as usize;
            let to = ((end - chunk_start) as usize).min(pt.len());
            if from >= to {
                return Err(JidarError::Integrity);
            }
            out.extend_from_slice(&pt[from..to]);
        }
        Ok(out)
    }

    /// Decrypts a blob when only its id is known (small derived-key blobs such as link thumbnails).
    pub fn read_by_id(&self, key: &[u8; KEY_LEN], id: &str) -> Result<Zeroizing<Vec<u8>>> {
        let mut count: u64 = 0;
        while self.chunk_path(id, count).exists() {
            count += 1;
        }
        if count == 0 {
            return Err(JidarError::Integrity);
        }
        let mut out = Zeroizing::new(Vec::new());
        for index in 0..count {
            let path = self.chunk_path(id, index);
            let ct = fs::read(&path).map_err(|_| JidarError::Integrity)?;
            let aad = chunk_aad(id, index, count, index + 1 == count);
            let pt = aead_decrypt(key, &aad, &ct)?;
            out.extend_from_slice(&pt);
        }
        Ok(out)
    }

    /// Verifies every chunk and the keyed digest without keeping the plaintext.
    pub fn verify(&self, key: &[u8; KEY_LEN], meta: &BlobMeta) -> Result<()> {
        self.read(key, meta).map(|_| ())
    }

    /// Removes a blob's chunk directory.
    pub fn delete(&self, id: &str) -> Result<()> {
        let dir = self.blob_dir(id);
        if dir.exists() {
            fs::remove_dir_all(&dir)
                .map_err(|e| JidarError::Storage(format!("cannot delete blob: {e}")))?;
        }
        Ok(())
    }
}

/// AAD binding a chunk to its blob id, index, count, format version, and final-chunk flag.
pub fn chunk_aad(id: &str, index: u64, count: u64, final_chunk: bool) -> Vec<u8> {
    let mut aad = Vec::with_capacity(64 + id.len());
    aad.extend_from_slice(b"jidar.blob.chunk.v1");
    aad.push(BLOB_FORMAT_VERSION);
    aad.extend_from_slice(&(id.len() as u32).to_be_bytes());
    aad.extend_from_slice(id.as_bytes());
    aad.extend_from_slice(&index.to_be_bytes());
    aad.extend_from_slice(&count.to_be_bytes());
    aad.push(u8::from(final_chunk));
    aad
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::random_key;

    fn temp_store(name: &str) -> BlobStore {
        let dir = std::env::temp_dir().join(format!(
            "jidar-blob-tests-{name}-{}",
            crate::crypto::random_hex(4)
        ));
        BlobStore::new(dir)
    }

    #[test]
    fn round_trip_small_and_empty() {
        let store = temp_store("roundtrip");
        let key = random_key();

        for data in [&b""[..], &b"hello jidar"[..]] {
            let meta = store
                .write(&key, &crate::crypto::random_hex(8), data)
                .unwrap();
            assert_eq!(meta.chunk_count, 1);
            let out = store.read(&key, &meta).unwrap();
            assert_eq!(&out[..], data);
            store.verify(&key, &meta).unwrap();
        }
    }

    #[test]
    fn multi_chunk_round_trip_and_range() {
        let store = temp_store("range");
        let key = random_key();
        let mut data = Vec::with_capacity(CHUNK_SIZE * 2 + 300);
        for i in 0..(CHUNK_SIZE * 2 + 300) {
            data.push((i % 251) as u8);
        }
        let id = crate::crypto::random_hex(8);
        let meta = store.write(&key, &id, &data).unwrap();
        assert_eq!(meta.chunk_count, 3);
        assert_eq!(&store.read(&key, &meta).unwrap()[..], &data[..]);

        // Range inside chunk 1.
        let start = (CHUNK_SIZE + 500) as u64;
        let len = 2000u64;
        let range = store.read_range(&key, &meta, start, len).unwrap();
        assert_eq!(&range[..], &data[start as usize..(start + len) as usize]);

        // Range straddling chunk 1 and 2.
        let start = (CHUNK_SIZE * 2 - 100) as u64;
        let len = 400u64;
        let range = store.read_range(&key, &meta, start, len).unwrap();
        assert_eq!(&range[..], &data[start as usize..(start + len) as usize]);

        // Range past the end clamps.
        let range = store
            .read_range(&key, &meta, data.len() as u64 - 10, 1000)
            .unwrap();
        assert_eq!(&range[..], &data[data.len() - 10..]);
    }

    #[test]
    fn chunk_aad_tamper_fails_closed() {
        let key = random_key();
        let id = "blob-a";
        let aad = chunk_aad(id, 1, 4, false);
        let ct = aead_encrypt(&key, &aad, b"payload").unwrap();
        // Baseline.
        assert!(aead_decrypt(&key, &aad, &ct).is_ok());
        // Each bound field breaks decryption when altered.
        assert!(aead_decrypt(&key, &chunk_aad("blob-b", 1, 4, false), &ct).is_err());
        assert!(aead_decrypt(&key, &chunk_aad(id, 2, 4, false), &ct).is_err());
        assert!(aead_decrypt(&key, &chunk_aad(id, 1, 5, false), &ct).is_err());
        assert!(aead_decrypt(&key, &chunk_aad(id, 1, 4, true), &ct).is_err());
        let mut other_version = chunk_aad(id, 1, 4, false);
        other_version[b"jidar.blob.chunk.v1".len()] ^= 0x01; // format version byte
        assert!(aead_decrypt(&key, &other_version, &ct).is_err());
    }

    #[test]
    fn reordered_chunks_fail_closed() {
        let store = temp_store("reorder");
        let key = random_key();
        let data = vec![7u8; CHUNK_SIZE + 10];
        let id = crate::crypto::random_hex(8);
        let meta = store.write(&key, &id, &data).unwrap();
        assert_eq!(meta.chunk_count, 2);

        let p0 = store.chunk_path(&id, 0);
        let p1 = store.chunk_path(&id, 1);
        let c0 = fs::read(&p0).unwrap();
        let c1 = fs::read(&p1).unwrap();
        fs::write(&p0, &c1).unwrap();
        fs::write(&p1, &c0).unwrap();

        assert!(store.read(&key, &meta).is_err());
    }

    #[test]
    fn truncated_blob_fails_closed() {
        let store = temp_store("truncate");
        let key = random_key();
        let data = vec![3u8; CHUNK_SIZE * 2 + 1];
        let id = crate::crypto::random_hex(8);
        let meta = store.write(&key, &id, &data).unwrap();
        assert_eq!(meta.chunk_count, 3);

        // Drop the last chunk: decryption fails.
        fs::remove_file(store.chunk_path(&id, 2)).unwrap();
        assert!(store.read(&key, &meta).is_err());

        // Drop the last byte inside a chunk: AEAD fails.
        let p1 = store.chunk_path(&id, 1);
        let mut ct = fs::read(&p1).unwrap();
        ct.pop();
        fs::write(&p1, &ct).unwrap();
        assert!(store.read(&key, &meta).is_err());
    }

    #[test]
    fn modified_ciphertext_fails() {
        let store = temp_store("tamper");
        let key = random_key();
        let data = b"important".to_vec();
        let id = crate::crypto::random_hex(8);
        let meta = store.write(&key, &id, &data).unwrap();
        let p = store.chunk_path(&id, 0);
        let mut ct = fs::read(&p).unwrap();
        let idx = ct.len() / 2;
        ct[idx] ^= 0xFF;
        fs::write(&p, &ct).unwrap();
        assert!(store.read(&key, &meta).is_err());
    }

    #[test]
    fn wrong_key_fails() {
        let store = temp_store("wrongkey");
        let key = random_key();
        let data = b"secret".to_vec();
        let id = crate::crypto::random_hex(8);
        let meta = store.write(&key, &id, &data).unwrap();
        let other = random_key();
        assert!(store.read(&other, &meta).is_err());
    }
}
