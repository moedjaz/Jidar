//! Jidar core: cryptography, vault storage and encrypted file storage.
//!
//! Pure Rust, no network, no telemetry, no UI. See `specs/architecture.md` for the
//! approved design this crate implements.

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. This line may not be accurate, and you can change it according to your needs. */

pub mod api;
pub mod backup;
pub mod blob;
pub mod collections;
pub mod crypto;
pub mod db;
pub mod documents;
pub mod error;
pub mod fetch;
pub mod files;
pub mod folders;
pub mod fsutil;
pub mod header;
pub mod keys;
pub mod links;
pub mod media_stream;
pub mod move_item;
pub mod notes;
pub mod recovery;
pub mod reminders;
pub mod search;
pub mod secrets;
pub mod smart_folders;
pub mod tags;
pub mod throttle;
pub mod vault;

pub use backup::{BackupInfo, BackupSummary};
pub use blob::{BlobMeta, BlobStore, CHUNK_SIZE};
pub use collections::Collection;
pub use crypto::{calibrate_kdf, KdfParams};
pub use documents::{Document, DocumentField, ExpiringItem};
pub use error::{JidarError, Result};
pub use files::FileRecord;
pub use header::VAULT_FORMAT_VERSION;
pub use links::{Link, PlaylistEntry};
pub use recovery::RecoveryPhrase;
pub use reminders::Reminder;
pub use secrets::Secret;
pub use tags::Tag;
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
