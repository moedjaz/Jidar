//! Jidar core: cryptography, vault storage and encrypted file storage.
//!
//! Pure Rust, no network, no telemetry, no UI. See `specs/architecture.md` for the
//! approved design this crate implements.

pub mod blob;
pub mod collections;
pub mod crypto;
pub mod db;
pub mod error;
pub mod files;
pub mod header;
pub mod keys;
pub mod recovery;
pub mod vault;

pub use blob::{BlobMeta, BlobStore, CHUNK_SIZE};
pub use collections::Collection;
pub use crypto::{calibrate_kdf, KdfParams};
pub use error::{JidarError, Result};
pub use files::FileRecord;
pub use header::VAULT_FORMAT_VERSION;
pub use recovery::RecoveryPhrase;
pub use vault::{Session, Vault};

/// Vault format version this build reads and writes.
pub fn format_version() -> u16 {
    VAULT_FORMAT_VERSION
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exposes_format_version() {
        assert_eq!(format_version(), 1);
    }
}
