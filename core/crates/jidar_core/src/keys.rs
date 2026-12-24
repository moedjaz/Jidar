use zeroize::{Zeroize, ZeroizeOnDrop, Zeroizing};

use crate::crypto::{aad, aead_decrypt, aead_encrypt, hkdf_derive, random_key, KEY_LEN};
use crate::error::{JidarError, Result};

/// The random 256-bit vault master key. Never derived from the passphrase.
/// Zeroized on drop.
#[derive(Clone, Zeroize, ZeroizeOnDrop)]
pub struct MasterKey([u8; KEY_LEN]);

impl MasterKey {
    pub fn generate() -> Self {
        let key = random_key();
        let mut bytes = [0u8; KEY_LEN];
        bytes.copy_from_slice(&key[..]);
        Self(bytes)
    }

    pub(crate) fn from_bytes(bytes: [u8; KEY_LEN]) -> Self {
        Self(bytes)
    }

    pub(crate) fn as_bytes(&self) -> &[u8; KEY_LEN] {
        &self.0
    }

    /// Key for SQLCipher (`vault.db`).
    pub(crate) fn db_key(&self) -> Zeroizing<[u8; KEY_LEN]> {
        hkdf_derive(&self.0, b"jidar/db-key/v1")
    }

    /// Key that wraps collection keys (and transitively file keys).
    pub(crate) fn wrap_key(&self) -> Zeroizing<[u8; KEY_LEN]> {
        hkdf_derive(&self.0, b"jidar/wrap-key/v1")
    }

    /// Key for AEAD-encrypting metadata columns in the database.
    pub(crate) fn meta_key(&self) -> Zeroizing<[u8; KEY_LEN]> {
        hkdf_derive(&self.0, b"jidar/meta-key/v1")
    }

    /// Key used to check a re-entered recovery phrase against the vault.
    pub(crate) fn recovery_check_key(&self) -> Zeroizing<[u8; KEY_LEN]> {
        hkdf_derive(&self.0, b"jidar/recovery-check/v1")
    }
}

impl std::fmt::Debug for MasterKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("MasterKey(<redacted>)")
    }
}

pub(crate) fn wrap_master_key(
    kek: &[u8; KEY_LEN],
    vault_id: &str,
    purpose: &[u8],
    master: &MasterKey,
) -> Result<Vec<u8>> {
    aead_encrypt(
        kek,
        &aad(&[b"jidar.master-key.v1", purpose, vault_id.as_bytes()]),
        master.as_bytes(),
    )
}

pub(crate) fn unwrap_master_key(
    kek: &[u8; KEY_LEN],
    vault_id: &str,
    purpose: &[u8],
    ciphertext: &[u8],
) -> Result<MasterKey> {
    let pt = aead_decrypt(
        kek,
        &aad(&[b"jidar.master-key.v1", purpose, vault_id.as_bytes()]),
        ciphertext,
    )
    .map_err(|_| JidarError::InvalidCredentials)?;
    if pt.len() != KEY_LEN {
        return Err(JidarError::InvalidCredentials);
    }
    let mut bytes = [0u8; KEY_LEN];
    bytes.copy_from_slice(&pt);
    Ok(MasterKey::from_bytes(bytes))
}

pub(crate) fn collection_key_aad(vault_id: &str, collection_id: &str) -> Vec<u8> {
    aad(&[
        b"jidar.collection-key.v1",
        vault_id.as_bytes(),
        collection_id.as_bytes(),
    ])
}

pub(crate) fn file_key_aad(vault_id: &str, collection_id: &str, file_id: &str) -> Vec<u8> {
    aad(&[
        b"jidar.file-key.v1",
        vault_id.as_bytes(),
        collection_id.as_bytes(),
        file_id.as_bytes(),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn master_key_zeroizes() {
        let mut key = MasterKey::generate();
        assert_ne!(*key.as_bytes(), [0u8; KEY_LEN]);
        key.zeroize();
        assert_eq!(*key.as_bytes(), [0u8; KEY_LEN]);
    }

    #[test]
    fn subkeys_differ_from_master_and_each_other() {
        let key = MasterKey::generate();
        let db = key.db_key();
        let wrap = key.wrap_key();
        let meta = key.meta_key();
        assert_ne!(&*db, key.as_bytes());
        assert_ne!(*db, *wrap);
        assert_ne!(*wrap, *meta);
    }

    #[test]
    fn wrapping_binds_vault_and_purpose() {
        let kek = random_key();
        let master = MasterKey::generate();
        let wrapped = wrap_master_key(&kek, "vault-a", b"passphrase", &master).unwrap();
        let opened = unwrap_master_key(&kek, "vault-a", b"passphrase", &wrapped).unwrap();
        assert_eq!(opened.as_bytes(), master.as_bytes());
        assert!(unwrap_master_key(&kek, "vault-b", b"passphrase", &wrapped).is_err());
        assert!(unwrap_master_key(&kek, "vault-a", b"recovery", &wrapped).is_err());
    }
}
