#[derive(Debug, thiserror::Error)]
pub enum JidarError {
    #[error("vault is locked")]
    Locked,
    #[error("invalid credentials")]
    InvalidCredentials,
    #[error("invalid recovery phrase")]
    InvalidRecoveryPhrase,
    #[error("a vault already exists at {0}")]
    VaultExists(String),
    #[error("no vault found at {0}")]
    VaultNotFound(String),
    #[error("unsupported vault format version {0}")]
    UnsupportedVersion(u16),
    #[error("integrity check failed")]
    Integrity,
    #[error("not found: {0}")]
    NotFound(String),
    #[error("storage error: {0}")]
    Storage(String),
    #[error("crypto error: {0}")]
    Crypto(String),
    #[error("already saved: {0}")]
    Duplicate(String),
}

pub type Result<T> = std::result::Result<T, JidarError>;
