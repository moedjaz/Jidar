use std::fs;
use std::path::{Path, PathBuf};

use rusqlite::Connection;

use crate::crypto::{
    calibrate_kdf, ct_eq, hex_encode, random_hex, random_vec, KdfParams, MAX_PASSPHRASE_LEN,
    MIN_PASSPHRASE_LEN, SALT_LEN,
};
use crate::db;
use crate::error::{JidarError, Result};
use crate::header::{
    now_unix, KeyWrap, VaultHeader, BLOBS_DIR, DB_FILE, HEADER_FILE, PURPOSE_PASSPHRASE,
    PURPOSE_RECOVERY, VAULT_FORMAT_VERSION,
};
use crate::keys::{unwrap_master_key, wrap_master_key, MasterKey};
use crate::recovery::RecoveryPhrase;

/// Keys of the header anchor stored inside the encrypted database.
const META_VAULT_ID: &str = "vault_id";
const META_EPOCH: &str = "header_epoch";
const META_DIGEST: &str = "header_digest";
const META_EPOCH_PENDING: &str = "header_epoch_pending";
const META_DIGEST_PENDING: &str = "header_digest_pending";

/// An unlocked vault session: the open encrypted database plus the in-memory master key.
/// Dropping or locking the session zeroizes all key material.
pub struct Session {
    vault_dir: PathBuf,
    header: VaultHeader,
    conn: Option<Connection>,
    master_key: Option<MasterKey>,
    recovery_unlocked: bool,
}

impl Session {
    pub(crate) fn new(
        vault_dir: PathBuf,
        header: VaultHeader,
        conn: Connection,
        master_key: MasterKey,
    ) -> Self {
        Self {
            vault_dir,
            header,
            conn: Some(conn),
            master_key: Some(master_key),
            recovery_unlocked: false,
        }
    }

    pub fn vault_id(&self) -> &str {
        &self.header.vault_id
    }

    pub fn vault_dir(&self) -> &Path {
        &self.vault_dir
    }

    pub fn header(&self) -> &VaultHeader {
        &self.header
    }

    pub fn is_locked(&self) -> bool {
        self.master_key.is_none() || self.conn.is_none()
    }

    /// True when this session was opened with the recovery phrase rather than
    /// the passphrase.
    pub fn unlocked_with_recovery(&self) -> bool {
        self.recovery_unlocked
    }

    /// Zeroizes the master key and closes the database. The session stays locked.
    pub fn lock(&mut self) {
        self.conn = None;
        self.master_key = None;
    }

    pub(crate) fn master(&self) -> Result<&MasterKey> {
        self.master_key.as_ref().ok_or(JidarError::Locked)
    }

    pub(crate) fn conn(&self) -> Result<&Connection> {
        self.conn.as_ref().ok_or(JidarError::Locked)
    }

    /// Proves knowledge of the current passphrase without changing anything.
    pub fn verify_passphrase(&self, passphrase: &str) -> Result<()> {
        let kek = self.header.passphrase.kdf.derive_kek(passphrase)?;
        let master = unwrap_master_key(
            &kek,
            &self.header.vault_id,
            PURPOSE_PASSPHRASE,
            &self.header.passphrase.ciphertext,
        )?;
        if !ct_eq(master.as_bytes(), self.master()?.as_bytes()) {
            return Err(JidarError::InvalidCredentials);
        }
        Ok(())
    }

    /// Proves knowledge of the recovery phrase for this vault.
    pub fn verify_recovery_phrase(&self, phrase: &str) -> Result<()> {
        let _entropy = RecoveryPhrase::validate(phrase)?;
        let normalized = RecoveryPhrase::normalize(phrase);
        let kek = self.header.recovery.kdf.derive_kek(&normalized)?;
        let master = unwrap_master_key(
            &kek,
            &self.header.vault_id,
            PURPOSE_RECOVERY,
            &self.header.recovery.ciphertext,
        )
        .map_err(|_| JidarError::InvalidRecoveryPhrase)?;
        if !ct_eq(master.as_bytes(), self.master()?.as_bytes()) {
            return Err(JidarError::InvalidRecoveryPhrase);
        }
        Ok(())
    }

    /// Writes a new header and re-anchors its epoch and digest in the encrypted
    /// database. The pending marker makes an interrupted update recoverable: a
    /// header written just before the crash is accepted and promoted on the
    /// next unlock, while an older header is rejected.
    fn persist_header(&mut self, new_header: VaultHeader) -> Result<()> {
        let meta_key = self.master()?.meta_key();
        let digest = hex_encode(&new_header.digest(&meta_key)?);
        let path = self.vault_dir.join(HEADER_FILE);
        let old_header = self.header.clone();

        let conn = self.conn()?;
        db::meta_set(conn, META_EPOCH_PENDING, &new_header.epoch.to_string())?;
        db::meta_set(conn, META_DIGEST_PENDING, &digest)?;

        if let Err(e) = new_header.write(&path) {
            let _ = db::meta_delete(conn, META_EPOCH_PENDING);
            let _ = db::meta_delete(conn, META_DIGEST_PENDING);
            return Err(e);
        }

        if let Err(e) = promote_anchor(conn, &new_header, &digest) {
            let _ = old_header.write(&path);
            let _ = db::meta_delete(conn, META_EPOCH_PENDING);
            let _ = db::meta_delete(conn, META_DIGEST_PENDING);
            return Err(e);
        }
        self.header = new_header;
        Ok(())
    }

    fn next_epoch(&self) -> u64 {
        self.header.epoch.saturating_add(1).max(1)
    }

    /// Re-wraps the master key under a new passphrase. Nothing else is re-encrypted.
    pub fn change_passphrase(&mut self, new_passphrase: &str) -> Result<()> {
        if new_passphrase.len() < MIN_PASSPHRASE_LEN {
            return Err(JidarError::Crypto(format!(
                "passphrase must be at least {MIN_PASSPHRASE_LEN} characters"
            )));
        }
        if new_passphrase.len() > MAX_PASSPHRASE_LEN {
            return Err(JidarError::Crypto(format!(
                "passphrase must be at most {MAX_PASSPHRASE_LEN} bytes"
            )));
        }
        let master = self.master()?.clone();
        let mut kdf = self.header.passphrase.kdf.clone();
        kdf.salt = random_vec(SALT_LEN);
        let kek = kdf.derive_kek(new_passphrase)?;
        let ciphertext = wrap_master_key(&kek, &self.header.vault_id, PURPOSE_PASSPHRASE, &master)?;
        let mut header = self.header.clone();
        header.epoch = self.next_epoch();
        header.passphrase = KeyWrap { kdf, ciphertext };
        self.persist_header(header)
    }

    /// Replaces the recovery phrase. The previous phrase stops working at once.
    pub fn rotate_recovery_phrase(&mut self) -> Result<RecoveryPhrase> {
        let master = self.master()?.clone();
        let phrase = RecoveryPhrase::generate()?;
        let mut kdf = self.header.recovery.kdf.clone();
        kdf.salt = random_vec(SALT_LEN);
        let kek = kdf.derive_kek(phrase.as_str())?;
        let ciphertext = wrap_master_key(&kek, &self.header.vault_id, PURPOSE_RECOVERY, &master)?;
        let mut header = self.header.clone();
        header.epoch = self.next_epoch();
        header.recovery = KeyWrap { kdf, ciphertext };
        self.persist_header(header)?;
        Ok(phrase)
    }

    /// Enrols a platform unlock key: returns a fresh random 32-byte secret that
    /// opens the biometric wrap of the master key. Callers gate this secret
    /// behind the platform's user-presence check (for example Windows Hello)
    /// and store it protected by the OS (for example DPAPI or the Keystore).
    pub fn enroll_biometric(&mut self) -> Result<Vec<u8>> {
        use crate::crypto::{hkdf_derive, random_key};
        use crate::header::{BiometricWrap, PURPOSE_BIOMETRIC};
        let master = self.master()?.clone();
        let secret = random_key();
        let bio_kek = hkdf_derive(&secret, b"jidar/biometric-wrap/v1");
        let ciphertext =
            wrap_master_key(&bio_kek, &self.header.vault_id, PURPOSE_BIOMETRIC, &master)?;
        let mut header = self.header.clone();
        header.epoch = self.next_epoch();
        header.biometric = Some(BiometricWrap {
            ciphertext,
            created_at: now_unix(),
        });
        self.persist_header(header)?;
        Ok(secret.to_vec())
    }

    /// Removes the platform unlock wrap. The passphrase and recovery phrase still work.
    pub fn disable_biometric(&mut self) -> Result<()> {
        if self.header.biometric.is_none() {
            return Ok(());
        }
        let mut header = self.header.clone();
        header.epoch = self.next_epoch();
        header.biometric = None;
        self.persist_header(header)
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.conn = None;
        self.master_key = None;
    }
}

fn anchor_digest(header: &VaultHeader, master: &MasterKey) -> Result<String> {
    let meta_key = master.meta_key();
    Ok(hex_encode(&header.digest(&meta_key)?))
}

/// Stores the anchor for a brand-new database (or an older vault that predates it).
fn anchor_header(conn: &Connection, header: &VaultHeader, master: &MasterKey) -> Result<()> {
    let digest = anchor_digest(header, master)?;
    conn.execute_batch("BEGIN IMMEDIATE;")
        .map_err(|e| JidarError::Storage(e.to_string()))?;
    let result = (|| -> Result<()> {
        db::meta_set(conn, META_VAULT_ID, &header.vault_id)?;
        db::meta_set(conn, META_EPOCH, &header.epoch.to_string())?;
        db::meta_set(conn, META_DIGEST, &digest)?;
        db::meta_delete(conn, META_EPOCH_PENDING)?;
        db::meta_delete(conn, META_DIGEST_PENDING)?;
        Ok(())
    })();
    match result {
        Ok(()) => conn
            .execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string())),
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK;");
            Err(e)
        }
    }
}

fn promote_anchor(conn: &Connection, header: &VaultHeader, digest: &str) -> Result<()> {
    conn.execute_batch("BEGIN IMMEDIATE;")
        .map_err(|e| JidarError::Storage(e.to_string()))?;
    let result = (|| -> Result<()> {
        db::meta_set(conn, META_EPOCH, &header.epoch.to_string())?;
        db::meta_set(conn, META_DIGEST, digest)?;
        db::meta_delete(conn, META_EPOCH_PENDING)?;
        db::meta_delete(conn, META_DIGEST_PENDING)?;
        Ok(())
    })();
    match result {
        Ok(()) => conn
            .execute_batch("COMMIT;")
            .map_err(|e| JidarError::Storage(e.to_string())),
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK;");
            Err(e)
        }
    }
}

/// Checks that the header on disk belongs to this database and is not an older
/// copy of it. Bootstraps the anchor for vaults created before it existed.
fn verify_anchor(conn: &Connection, header: &VaultHeader, master: &MasterKey) -> Result<()> {
    let stored_id = db::meta_get(conn, META_VAULT_ID)?;
    let Some(stored_id) = stored_id else {
        // Vaults created before the anchor existed always have epoch 1. A
        // database without an anchor paired with a newer header is a rollback.
        if header.epoch != 1 {
            return Err(JidarError::HeaderMismatch);
        }
        return anchor_header(conn, header, master);
    };
    if stored_id != header.vault_id {
        return Err(JidarError::HeaderMismatch);
    }
    let digest = anchor_digest(header, master)?;
    let current_epoch = db::meta_get(conn, META_EPOCH)?
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(0);
    let current_digest = db::meta_get(conn, META_DIGEST)?;
    if current_epoch == header.epoch && current_digest.as_deref() == Some(digest.as_str()) {
        return Ok(());
    }
    let pending_epoch = db::meta_get(conn, META_EPOCH_PENDING)?.and_then(|v| v.parse::<u64>().ok());
    let pending_digest = db::meta_get(conn, META_DIGEST_PENDING)?;
    if pending_epoch == Some(header.epoch) && pending_digest.as_deref() == Some(digest.as_str()) {
        return promote_anchor(conn, header, &digest);
    }
    Err(JidarError::HeaderMismatch)
}

fn validate_new_passphrase(passphrase: &str) -> Result<()> {
    if passphrase.len() < MIN_PASSPHRASE_LEN {
        return Err(JidarError::Crypto(format!(
            "passphrase must be at least {MIN_PASSPHRASE_LEN} characters"
        )));
    }
    if passphrase.len() > MAX_PASSPHRASE_LEN {
        return Err(JidarError::Crypto(format!(
            "passphrase must be at most {MAX_PASSPHRASE_LEN} bytes"
        )));
    }
    Ok(())
}

/// A vault directory: header, encrypted database, and encrypted blob store.
pub struct Vault {
    dir: PathBuf,
}

impl Vault {
    pub fn new(dir: impl Into<PathBuf>) -> Self {
        Self { dir: dir.into() }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn exists(&self) -> bool {
        self.dir.join(HEADER_FILE).is_file()
    }

    pub fn header(&self) -> Result<VaultHeader> {
        VaultHeader::read(&self.dir.join(HEADER_FILE))
    }

    /// Creates a new vault: random master key, passphrase wrap, recovery wrap,
    /// encrypted database with the current schema, and an empty blob store.
    /// Returns the vault and its one-time 24-word recovery phrase.
    pub fn create(
        dir: impl Into<PathBuf>,
        passphrase: &str,
        kdf: Option<KdfParams>,
    ) -> Result<(Self, RecoveryPhrase)> {
        let vault = Self::new(dir);
        if vault.exists() {
            return Err(JidarError::VaultExists(vault.dir.display().to_string()));
        }
        validate_new_passphrase(passphrase)?;
        fs::create_dir_all(vault.dir.join(BLOBS_DIR)).map_err(|e| {
            crate::error::io_error("cannot create vault directory", &vault.dir, &e)
        })?;

        let vault_id = random_hex(16);
        let master = MasterKey::generate();

        let pass_kdf = kdf.unwrap_or_else(|| calibrate_kdf(0.75));
        pass_kdf.validate()?;
        let pass_kek = pass_kdf.derive_kek(passphrase)?;
        let pass_ciphertext = wrap_master_key(&pass_kek, &vault_id, PURPOSE_PASSPHRASE, &master)?;

        let phrase = RecoveryPhrase::generate()?;
        let recovery_kdf = KdfParams {
            version: pass_kdf.version,
            m_cost: pass_kdf.m_cost,
            t_cost: pass_kdf.t_cost,
            p_cost: pass_kdf.p_cost,
            salt: random_vec(SALT_LEN),
        };
        let recovery_kek = recovery_kdf.derive_kek(phrase.as_str())?;
        let recovery_ciphertext =
            wrap_master_key(&recovery_kek, &vault_id, PURPOSE_RECOVERY, &master)?;

        let header = VaultHeader {
            format_version: VAULT_FORMAT_VERSION,
            epoch: 1,
            vault_id,
            created_at: now_unix(),
            passphrase: KeyWrap {
                kdf: pass_kdf,
                ciphertext: pass_ciphertext,
            },
            recovery: KeyWrap {
                kdf: recovery_kdf,
                ciphertext: recovery_ciphertext,
            },
            biometric: None,
        };

        let db_path = vault.dir.join(DB_FILE);
        {
            let conn = db::create_encrypted(&db_path, &master.db_key())?;
            db::migrate(&conn)?;
            anchor_header(&conn, &header, &master)?;
        }
        // The header is the commit point: until it exists the directory is not a vault.
        if let Err(e) = header.write(&vault.dir.join(HEADER_FILE)) {
            let _ = fs::remove_file(&db_path);
            return Err(e);
        }
        Ok((vault, phrase))
    }

    /// Unlocks the vault with the passphrase. A wrong passphrase fails closed.
    pub fn unlock(&self, passphrase: &str) -> Result<Session> {
        let header = self.header()?;
        let kek = header.passphrase.kdf.derive_kek(passphrase)?;
        let master = unwrap_master_key(
            &kek,
            &header.vault_id,
            PURPOSE_PASSPHRASE,
            &header.passphrase.ciphertext,
        )?;
        let conn = db::open_encrypted(&self.dir.join(DB_FILE), &master.db_key())?;
        db::migrate(&conn)?;
        verify_anchor(&conn, &header, &master)?;
        Ok(Session::new(self.dir.clone(), header, conn, master))
    }

    /// Unlocks the vault with the 24-word recovery phrase. A wrong phrase fails closed.
    pub fn unlock_with_recovery(&self, phrase: &str) -> Result<Session> {
        let _entropy = RecoveryPhrase::validate(phrase)?;
        let normalized = RecoveryPhrase::normalize(phrase);
        let header = self.header()?;
        let kek = header.recovery.kdf.derive_kek(&normalized)?;
        let master = unwrap_master_key(
            &kek,
            &header.vault_id,
            PURPOSE_RECOVERY,
            &header.recovery.ciphertext,
        )
        .map_err(|_| JidarError::InvalidRecoveryPhrase)?;
        let conn = db::open_encrypted(&self.dir.join(DB_FILE), &master.db_key())?;
        db::migrate(&conn)?;
        verify_anchor(&conn, &header, &master)?;
        let mut session = Session::new(self.dir.clone(), header, conn, master);
        session.recovery_unlocked = true;
        Ok(session)
    }

    /// Changes the passphrase after proving knowledge of the current one.
    pub fn change_passphrase(&self, current_passphrase: &str, new_passphrase: &str) -> Result<()> {
        let mut session = self.unlock(current_passphrase)?;
        session.change_passphrase(new_passphrase)
    }

    /// True when the vault has a platform unlock wrap (for example Windows Hello).
    pub fn has_biometric(&self) -> Result<bool> {
        Ok(self.header()?.biometric.is_some())
    }

    /// Unlocks the vault with a platform unlock secret issued by `enroll_biometric`.
    /// A wrong or stale secret fails closed as invalid credentials.
    pub fn unlock_with_biometric(&self, secret: &[u8]) -> Result<Session> {
        use crate::crypto::hkdf_derive;
        use crate::header::PURPOSE_BIOMETRIC;
        let header = self.header()?;
        let slot = header
            .biometric
            .clone()
            .ok_or(JidarError::InvalidCredentials)?;
        if secret.len() != 32 {
            return Err(JidarError::InvalidCredentials);
        }
        let mut raw = zeroize::Zeroizing::new([0u8; 32]);
        raw.copy_from_slice(secret);
        let bio_kek = hkdf_derive(&raw, b"jidar/biometric-wrap/v1");
        let master = unwrap_master_key(
            &bio_kek,
            &header.vault_id,
            PURPOSE_BIOMETRIC,
            &slot.ciphertext,
        )
        .map_err(|_| JidarError::InvalidCredentials)?;
        let conn = db::open_encrypted(&self.dir.join(DB_FILE), &master.db_key())?;
        db::migrate(&conn)?;
        verify_anchor(&conn, &header, &master)?;
        Ok(Session::new(self.dir.clone(), header, conn, master))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::KdfParams;

    fn header_with_epoch(epoch: u64, master: &MasterKey) -> VaultHeader {
        let kdf = KdfParams::fast_for_tests();
        let kek = kdf.derive_kek("correct horse battery staple").unwrap();
        let ciphertext = wrap_master_key(&kek, "vault-id", PURPOSE_PASSPHRASE, master).unwrap();
        let recovery_kdf = KdfParams::fast_for_tests();
        let recovery_kek = recovery_kdf.derive_kek("phrase").unwrap();
        let recovery_ciphertext =
            wrap_master_key(&recovery_kek, "vault-id", PURPOSE_RECOVERY, master).unwrap();
        VaultHeader {
            format_version: VAULT_FORMAT_VERSION,
            epoch,
            vault_id: "vault-id".into(),
            created_at: 0,
            passphrase: KeyWrap {
                kdf,
                ciphertext,
            },
            recovery: KeyWrap {
                kdf: recovery_kdf,
                ciphertext: recovery_ciphertext,
            },
            biometric: None,
        }
    }

    #[test]
    fn anchorless_database_is_only_accepted_for_epoch_one_headers() {
        let dir = std::env::temp_dir().join(format!("jidar-anchor-{}", random_hex(4)));
        fs::create_dir_all(&dir).unwrap();
        let master = MasterKey::generate();
        let conn = db::create_encrypted(&dir.join(DB_FILE), &master.db_key()).unwrap();
        db::migrate(&conn).unwrap();

        // A pre-anchor database paired with a newer header is a rollback.
        let newer = header_with_epoch(2, &master);
        assert!(matches!(
            verify_anchor(&conn, &newer, &master),
            Err(JidarError::HeaderMismatch)
        ));

        // The same database paired with the original epoch-1 header bootstraps
        // the anchor once and then verifies normally.
        let first = header_with_epoch(1, &master);
        verify_anchor(&conn, &first, &master).unwrap();
        verify_anchor(&conn, &first, &master).unwrap();
        // A different header of the same epoch no longer matches the anchor.
        let mut other = first.clone();
        other.created_at = 99;
        assert!(matches!(
            verify_anchor(&conn, &other, &master),
            Err(JidarError::HeaderMismatch)
        ));
        let _ = fs::remove_dir_all(&dir);
    }
}
