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
    #[error("too many attempts; try again in {0}s")]
    TooManyAttempts(u64),
    #[error("vault database is missing or unreadable: {0}")]
    VaultDatabaseMissing(String),
    #[error("vault header does not match this vault database (rollback or tampering detected)")]
    HeaderMismatch,
}

pub type Result<T> = std::result::Result<T, JidarError>;

/// Maps a filesystem failure to a clear, user-facing error without leaking
/// unrelated process detail. Paths and the OS reason are kept so problems stay
/// diagnosable.
pub fn io_error(context: &str, path: &std::path::Path, e: &std::io::Error) -> JidarError {
    use std::io::ErrorKind;
    let reason = match e.kind() {
        ErrorKind::NotFound => "path not found".to_string(),
        ErrorKind::PermissionDenied => "permission denied".to_string(),
        ErrorKind::AlreadyExists => "already exists".to_string(),
        ErrorKind::InvalidInput => "invalid path".to_string(),
        _ => match e.raw_os_error() {
            // Windows: ERROR_HANDLE_DISK_FULL / ERROR_DISK_FULL.
            Some(39) | Some(112) if cfg!(windows) => "not enough disk space".to_string(),
            // Unix: ENOSPC / EDQUOT.
            Some(28) | Some(122) if !cfg!(windows) => "not enough disk space".to_string(),
            _ => e.to_string(),
        },
    };
    JidarError::Storage(format!("{context} ({}): {reason}", path.display()))
}
