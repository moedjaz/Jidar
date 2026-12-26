use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::crypto::{blake3_keyed, KdfParams, KEY_LEN};
use crate::error::{JidarError, Result};

pub const VAULT_FORMAT_VERSION: u16 = 1;
pub const HEADER_FILE: &str = "header";
pub const DB_FILE: &str = "vault.db";
pub const BLOBS_DIR: &str = "blobs";

pub const PURPOSE_PASSPHRASE: &[u8] = b"passphrase";
pub const PURPOSE_RECOVERY: &[u8] = b"recovery";
pub const PURPOSE_BIOMETRIC: &[u8] = b"biometric";

/// One wrapped copy of the master key, with the KDF parameters that produced its KEK.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct KeyWrap {
    pub kdf: KdfParams,
    pub ciphertext: Vec<u8>,
}


/// A wrapped copy of the master key that a platform unlock key (for example a
/// Windows Hello-gated secret) can open.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct BiometricWrap {
    pub ciphertext: Vec<u8>,
    pub created_at: u64,
}

fn default_epoch() -> u64 {
    1
}

/// The plaintext vault header. Holds no secret: only salts and wrapped keys.
/// `epoch` increases on every credential change and is anchored in the
/// encrypted database so an old copy of this file cannot be replayed.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultHeader {
    pub format_version: u16,
    #[serde(default = "default_epoch")]
    pub epoch: u64,
    pub vault_id: String,
    pub created_at: u64,
    pub passphrase: KeyWrap,
    pub recovery: KeyWrap,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub biometric: Option<BiometricWrap>,
}

impl VaultHeader {
    pub fn write(&self, path: &Path) -> Result<()> {
        let json = serde_json::to_vec_pretty(self)
            .map_err(|e| JidarError::Storage(format!("cannot serialize header: {e}")))?;
        crate::fsutil::write_atomic(path, &json, "cannot write vault header")
    }

    pub fn read(path: &Path) -> Result<Self> {
        let bytes = fs::read(path).map_err(|e| match e.kind() {
            std::io::ErrorKind::NotFound => JidarError::VaultNotFound(path.display().to_string()),
            _ => crate::error::io_error("cannot read vault header", path, &e),
        })?;
        let header: VaultHeader = serde_json::from_slice(&bytes)
            .map_err(|_| JidarError::Storage(format!("corrupt vault header in {}", path.display())))?;
        if header.format_version != VAULT_FORMAT_VERSION {
            return Err(JidarError::UnsupportedVersion(header.format_version));
        }
        header.passphrase.kdf.validate()?;
        header.recovery.kdf.validate()?;
        Ok(header)
    }

    /// Keyed digest of the whole header, anchored in the encrypted database.
    pub fn digest(&self, meta_key: &[u8; KEY_LEN]) -> Result<Vec<u8>> {
        let json = serde_json::to_vec(self)
            .map_err(|e| JidarError::Storage(format!("cannot serialize header: {e}")))?;
        Ok(blake3_keyed(meta_key, &json).to_vec())
    }
}

pub fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}
