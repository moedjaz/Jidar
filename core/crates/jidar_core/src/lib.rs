//! Jidar core: cryptography, vault storage and file encryption.
//!
//! Phase 2 scaffold. Crypto, storage and bridge modules land in the implementation
//! steps that follow; see `specs/architecture.md`.

pub const FORMAT_VERSION: u16 = 1;

#[derive(Debug, thiserror::Error)]
pub enum JidarError {
    #[error("vault is locked")]
    Locked,
    #[error("invalid credentials")]
    InvalidCredentials,
    #[error("storage error: {0}")]
    Storage(String),
    #[error("crypto error: {0}")]
    Crypto(String),
}

pub type Result<T> = std::result::Result<T, JidarError>;

/// Returns the vault format version this build reads and writes.
pub fn format_version() -> u16 {
    FORMAT_VERSION
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exposes_format_version() {
        assert_eq!(format_version(), 1);
    }
}
