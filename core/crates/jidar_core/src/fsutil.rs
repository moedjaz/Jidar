//! Small filesystem helpers shared by the vault, blob store, exports and backups.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use crate::error::{io_error, Result};

/// A unique sibling path next to `path` for staging a write.
pub fn temp_sibling(path: &Path) -> PathBuf {
    static COUNTER: AtomicU64 = AtomicU64::new(1);
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("jidar");
    let file_name = format!(".{name}.{}.{n}.tmp", std::process::id());
    match path.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent.join(file_name),
        _ => PathBuf::from(file_name),
    }
}

/// Writes `bytes` to a sibling temp file, flushes it to disk and renames it over
/// `path`, so an interrupted write never leaves a partial or truncated file at
/// `path`.
pub fn write_atomic(path: &Path, bytes: &[u8], context: &str) -> Result<()> {
    write_atomic_inner(path, bytes, context, true)
}

/// Same staged write without the final flush: the rename still makes it atomic,
/// and large user-chosen exports do not pay for a full disk sync.
pub fn write_atomic_relaxed(path: &Path, bytes: &[u8], context: &str) -> Result<()> {
    write_atomic_inner(path, bytes, context, false)
}

fn write_atomic_inner(path: &Path, bytes: &[u8], context: &str, sync: bool) -> Result<()> {
    let tmp = temp_sibling(path);
    let result = (|| -> Result<()> {
        let mut file = fs::File::create(&tmp).map_err(|e| io_error(context, &tmp, &e))?;
        file.write_all(bytes)
            .map_err(|e| io_error(context, &tmp, &e))?;
        if sync {
            file.sync_all().map_err(|e| io_error(context, &tmp, &e))?;
        }
        Ok(())
    })();
    if let Err(err) = result {
        let _ = fs::remove_file(&tmp);
        return Err(err);
    }
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        io_error(context, path, &e)
    })
}
