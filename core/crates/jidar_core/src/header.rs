use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::crypto::KdfParams;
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

/// The plaintext vault header. Holds no secret: only salts and wrapped keys.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultHeader {
    pub format_version: u16,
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
        fs::write(path, json).map_err(|e| JidarError::Storage(format!("cannot write header: {e}")))
    }

    pub fn read(path: &Path) -> Result<Self> {
        let bytes = fs::read(path)
            .map_err(|_| JidarError::VaultNotFound(path.display().to_string()))?;
        let header: VaultHeader = serde_json::from_slice(&bytes)
            .map_err(|e| JidarError::Storage(format!("corrupt header: {e}")))?;
        if header.format_version != VAULT_FORMAT_VERSION {
            return Err(JidarError::UnsupportedVersion(header.format_version));
        }
        Ok(header)
    }
}

pub fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}
