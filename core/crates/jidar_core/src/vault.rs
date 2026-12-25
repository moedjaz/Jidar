use std::fs;
use std::path::{Path, PathBuf};

use rusqlite::Connection;

use crate::crypto::{calibrate_kdf, random_hex, random_vec, KdfParams, SALT_LEN};
use crate::db;
use crate::error::{JidarError, Result};
use crate::header::{
    now_unix, KeyWrap, VaultHeader, BLOBS_DIR, DB_FILE, HEADER_FILE, PURPOSE_PASSPHRASE,
    PURPOSE_RECOVERY, VAULT_FORMAT_VERSION,
};
use crate::keys::{unwrap_master_key, wrap_master_key, MasterKey};
use crate::recovery::RecoveryPhrase;

/// An unlocked vault session: the open encrypted database plus the in-memory master key.
/// Dropping or locking the session zeroizes all key material.
pub struct Session {
    vault_dir: PathBuf,
    header: VaultHeader,
    conn: Option<Connection>,
    master_key: Option<MasterKey>,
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

    /// Re-wraps the master key under a new passphrase. Nothing else is re-encrypted.
    pub fn change_passphrase(&mut self, new_passphrase: &str) -> Result<()> {
        if new_passphrase.is_empty() {
            return Err(JidarError::Crypto(
                "passphrase must not be empty".into(),
            ));
        }
        let master = self.master()?.clone();
        let mut kdf = self.header.passphrase.kdf.clone();
        kdf.salt = random_vec(SALT_LEN);
        let kek = kdf.derive_kek(new_passphrase)?;
        let ciphertext = wrap_master_key(
            &kek,
            &self.header.vault_id,
            PURPOSE_PASSPHRASE,
            &master,
        )?;
        let mut header = self.header.clone();
        header.passphrase = KeyWrap { kdf, ciphertext };
        header.write(&self.vault_dir.join(HEADER_FILE))?;
        self.header = header;
        Ok(())
    }

    /// Enrols a platform unlock key: returns a fresh random 32-byte secret (hex)
    /// that opens the biometric wrap of the master key. Callers gate this secret
    /// behind the platform's user-presence check (for example Windows Hello) and
    /// store it protected by the OS (for example DPAPI).
    pub fn enroll_biometric(&mut self) -> Result<String> {
        use crate::crypto::{hex_encode, hkdf_derive, random_key};
        use crate::header::{BiometricWrap, PURPOSE_BIOMETRIC};
        let master = self.master()?.clone();
        let secret = random_key();
        let bio_kek = hkdf_derive(&secret, b"jidar/biometric-wrap/v1");
        let ciphertext =
            wrap_master_key(&bio_kek, &self.header.vault_id, PURPOSE_BIOMETRIC, &master)?;
        let mut header = self.header.clone();
        header.biometric = Some(BiometricWrap {
            ciphertext,
            created_at: now_unix(),
        });
        header.write(&self.vault_dir.join(HEADER_FILE))?;
        self.header = header;
        Ok(hex_encode(&*secret))
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.conn = None;
        self.master_key = None;
    }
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
    /// encrypted database with schema v1, and an empty blob store.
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
        if passphrase.is_empty() {
            return Err(JidarError::Crypto(
                "passphrase must not be empty".into(),
            ));
        }
        fs::create_dir_all(vault.dir.join(BLOBS_DIR))
            .map_err(|e| JidarError::Storage(format!("cannot create vault directory: {e}")))?;

        let vault_id = random_hex(16);
        let master = MasterKey::generate();

        let pass_kdf = kdf.unwrap_or_else(|| calibrate_kdf(0.75));
        let pass_kek = pass_kdf.derive_kek(passphrase)?;
        let pass_ciphertext =
            wrap_master_key(&pass_kek, &vault_id, PURPOSE_PASSPHRASE, &master)?;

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
        header.write(&vault.dir.join(HEADER_FILE))?;

        let db_key = master.db_key();
        let conn = db::open_encrypted(&vault.dir.join(DB_FILE), &db_key)?;
        db::migrate(&conn)?;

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
        Ok(Session::new(self.dir.clone(), header, conn, master))
    }

    /// Unlocks the vault with the 24-word recovery phrase. A wrong phrase fails closed.
    pub fn unlock_with_recovery(&self, phrase: &str) -> Result<Session> {
        let _entropy = RecoveryPhrase::validate(phrase)?;
        let header = self.header()?;
        let kek = header.recovery.kdf.derive_kek(phrase)?;
        let master = unwrap_master_key(
            &kek,
            &header.vault_id,
            PURPOSE_RECOVERY,
            &header.recovery.ciphertext,
        )
        .map_err(|_| JidarError::InvalidRecoveryPhrase)?;
        let conn = db::open_encrypted(&self.dir.join(DB_FILE), &master.db_key())?;
        db::migrate(&conn)?;
        Ok(Session::new(self.dir.clone(), header, conn, master))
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

    /// Removes the platform unlock wrap. The passphrase and recovery phrase still work.
    pub fn disable_biometric(&self) -> Result<()> {
        let mut header = self.header()?;
        if header.biometric.is_none() {
            return Ok(());
        }
        header.biometric = None;
        header.write(&self.dir.join(HEADER_FILE))
    }

    /// Unlocks the vault with a platform unlock secret issued by `enroll_biometric`.
    /// A wrong or stale secret fails closed as invalid credentials.
    pub fn unlock_with_biometric(&self, secret_hex: &str) -> Result<Session> {
        use crate::crypto::{hex_decode, hkdf_derive};
        use crate::header::PURPOSE_BIOMETRIC;
        let header = self.header()?;
        let slot = header
            .biometric
            .clone()
            .ok_or(JidarError::InvalidCredentials)?;
        let bytes = hex_decode(secret_hex).map_err(|_| JidarError::InvalidCredentials)?;
        if bytes.len() != 32 {
            return Err(JidarError::InvalidCredentials);
        }
        let mut raw = [0u8; 32];
        raw.copy_from_slice(&bytes);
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
        Ok(Session::new(self.dir.clone(), header, conn, master))
    }
}
