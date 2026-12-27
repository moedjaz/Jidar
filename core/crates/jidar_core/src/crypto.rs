use std::time::Instant;

use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use zeroize::Zeroizing;

use crate::error::{JidarError, Result};

pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 24;
pub const TAG_LEN: usize = 16;
pub const SALT_LEN: usize = 16;
pub const KDF_PARAMS_VERSION: u32 = 1;

/// Argon2id policy bounds. Passphrases shorter than the floor or parameters
/// outside these ranges are refused instead of silently weakening a vault or
/// letting a crafted header trigger a memory/CPU denial of service.
pub const MIN_KDF_M_COST: u32 = 19 * 1024;
pub const MIN_KDF_T_COST: u32 = 2;
pub const MAX_KDF_M_COST: u32 = 1024 * 1024;
pub const MAX_KDF_T_COST: u32 = 10;
pub const MAX_KDF_P_COST: u32 = 4;
pub const MIN_PASSPHRASE_LEN: usize = 8;
pub const MAX_PASSPHRASE_LEN: usize = 1024;

/// Argon2id parameters, versioned and stored in the vault header.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct KdfParams {
    pub version: u32,
    /// Memory cost in KiB.
    pub m_cost: u32,
    /// Iteration count.
    pub t_cost: u32,
    /// Parallelism lanes.
    pub p_cost: u32,
    /// Per-wrapper random salt.
    pub salt: Vec<u8>,
}

impl KdfParams {
    pub fn new(m_cost: u32, t_cost: u32, p_cost: u32) -> Self {
        Self {
            version: KDF_PARAMS_VERSION,
            m_cost,
            t_cost,
            p_cost,
            salt: random_vec(SALT_LEN),
        }
    }

    /// Lowest-cost parameters accepted by the policy, used by tests.
    pub fn fast_for_tests() -> Self {
        Self::new(MIN_KDF_M_COST, MIN_KDF_T_COST, 1)
    }

    /// Refuses parameters outside the Argon2id policy bounds.
    pub fn validate(&self) -> Result<()> {
        if self.version != KDF_PARAMS_VERSION {
            return Err(JidarError::Crypto(format!(
                "unsupported KDF params version {}",
                self.version
            )));
        }
        if self.m_cost < MIN_KDF_M_COST || self.m_cost > MAX_KDF_M_COST {
            return Err(JidarError::Crypto(format!(
                "Argon2 memory cost {} KiB is outside the allowed range",
                self.m_cost
            )));
        }
        if self.t_cost < MIN_KDF_T_COST || self.t_cost > MAX_KDF_T_COST {
            return Err(JidarError::Crypto(format!(
                "Argon2 time cost {} is outside the allowed range",
                self.t_cost
            )));
        }
        if self.p_cost == 0 || self.p_cost > MAX_KDF_P_COST {
            return Err(JidarError::Crypto(format!(
                "Argon2 parallelism {} is outside the allowed range",
                self.p_cost
            )));
        }
        if self.salt.len() != SALT_LEN {
            return Err(JidarError::Crypto("invalid Argon2 salt length".into()));
        }
        Ok(())
    }

    /// Derives the key-encryption key from a passphrase (or recovery phrase).
    pub fn derive_kek(&self, passphrase: &str) -> Result<Zeroizing<[u8; KEY_LEN]>> {
        self.validate()?;
        if passphrase.len() > MAX_PASSPHRASE_LEN {
            return Err(JidarError::Crypto(format!(
                "passphrase is longer than {MAX_PASSPHRASE_LEN} bytes"
            )));
        }
        let params = Params::new(self.m_cost, self.t_cost, self.p_cost, Some(KEY_LEN))
            .map_err(|e| JidarError::Crypto(format!("invalid Argon2 params: {e}")))?;
        let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
        let mut out = Zeroizing::new([0u8; KEY_LEN]);
        argon
            .hash_password_into(passphrase.as_bytes(), &self.salt, &mut out[..])
            .map_err(|e| JidarError::Crypto(format!("Argon2id failed: {e}")))?;
        Ok(out)
    }
}

/// Measures Argon2id on this device and picks parameters targeting `target_secs`.
pub fn calibrate_kdf(target_secs: f32) -> KdfParams {
    let mut m_cost: u32 = 64 * 1024;
    let t_cost: u32 = 3;
    let p_cost: u32 = 1;
    let salt = random_vec(SALT_LEN);
    let mut params = KdfParams {
        version: KDF_PARAMS_VERSION,
        m_cost,
        t_cost,
        p_cost,
        salt,
    };

    for _ in 0..3 {
        let probe = KdfParams {
            version: KDF_PARAMS_VERSION,
            m_cost,
            t_cost,
            p_cost,
            salt: params.salt.clone(),
        };
        let start = Instant::now();
        let ok = probe.derive_kek("jidar-calibration-passphrase").is_ok();
        let elapsed = start.elapsed().as_secs_f32();
        if !ok || elapsed >= 0.05 {
            let ratio = if ok { (target_secs / elapsed).clamp(0.25, 4.0) } else { 1.0 };
            let next = ((m_cost as f32) * ratio) as u32;
            m_cost = next.clamp(MIN_KDF_M_COST.max(8 * p_cost), MAX_KDF_M_COST);
            params.m_cost = m_cost;
            if (elapsed - target_secs).abs() <= target_secs * 0.35 {
                break;
            }
        } else {
            m_cost = (m_cost.saturating_mul(2)).min(MAX_KDF_M_COST);
            params.m_cost = m_cost;
        }
    }

    // A final spot check evens out the noise of a single sample: a run that
    // lands well under the target is scaled up once, a slow one scaled down.
    let check = KdfParams {
        version: KDF_PARAMS_VERSION,
        m_cost,
        t_cost,
        p_cost,
        salt: params.salt.clone(),
    };
    let start = Instant::now();
    if check.derive_kek("jidar-calibration-passphrase").is_ok() {
        let elapsed = start.elapsed().as_secs_f32();
        if elapsed > 0.0 && (elapsed < target_secs * 0.5 || elapsed > target_secs * 1.5) {
            let ratio = (target_secs / elapsed).clamp(0.5, 2.0);
            params.m_cost = ((m_cost as f32) * ratio) as u32;
            params.m_cost = params.m_cost.clamp(MIN_KDF_M_COST.max(8 * p_cost), MAX_KDF_M_COST);
        }
    }
    params
}

/// Constant-time equality for digests and MACs.
pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

/// HKDF-SHA256 single-block subkey (32 bytes).
pub fn hkdf_derive(ikm: &[u8; KEY_LEN], info: &[u8]) -> Zeroizing<[u8; KEY_LEN]> {
    let hk = Hkdf::<Sha256>::new(None, ikm);
    let mut okm = Zeroizing::new([0u8; KEY_LEN]);
    hk.expand(info, &mut okm[..])
        .expect("32 bytes is a valid HKDF-SHA256 output length");
    okm
}

/// XChaCha20-Poly1305 encryption. Output is `nonce || ciphertext || tag`.
pub fn aead_encrypt(key: &[u8; KEY_LEN], aad: &[u8], plaintext: &[u8]) -> Result<Vec<u8>> {
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key));
    let mut nonce = [0u8; NONCE_LEN];
    OsRng.fill_bytes(&mut nonce);
    let ct = cipher
        .encrypt(
            XNonce::from_slice(&nonce),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| JidarError::Crypto("encryption failed".into()))?;
    let mut out = Vec::with_capacity(NONCE_LEN + ct.len());
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&ct);
    Ok(out)
}

/// XChaCha20-Poly1305 authenticated decryption of `nonce || ciphertext || tag`.
pub fn aead_decrypt(key: &[u8; KEY_LEN], aad: &[u8], blob: &[u8]) -> Result<Zeroizing<Vec<u8>>> {
    if blob.len() < NONCE_LEN + TAG_LEN {
        return Err(JidarError::Crypto("ciphertext is too short".into()));
    }
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key));
    let (nonce, ct) = blob.split_at(NONCE_LEN);
    let pt = cipher
        .decrypt(
            XNonce::from_slice(nonce),
            Payload {
                msg: ct,
                aad,
            },
        )
        .map_err(|_| JidarError::Crypto("decryption failed".into()))?;
    Ok(Zeroizing::new(pt))
}

pub fn random_bytes(len: usize) -> Vec<u8> {
    let mut out = vec![0u8; len];
    OsRng.fill_bytes(&mut out);
    out
}

pub fn random_vec(len: usize) -> Vec<u8> {
    random_bytes(len)
}

pub fn random_key() -> Zeroizing<[u8; KEY_LEN]> {
    let mut key = Zeroizing::new([0u8; KEY_LEN]);
    OsRng.fill_bytes(&mut key[..]);
    key
}

pub fn random_hex(len_bytes: usize) -> String {
    let bytes = random_bytes(len_bytes);
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        out.push_str(&format!("{b:02x}"));
    }
    out
}

pub fn hex_encode(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        out.push_str(&format!("{b:02x}"));
    }
    out
}

/// Length-prefixed AAD binding so concatenated fields cannot be ambiguous.
pub fn aad(parts: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    for part in parts {
        out.extend_from_slice(&(part.len() as u32).to_be_bytes());
        out.extend_from_slice(part);
    }
    out
}

pub fn blake3_keyed(key: &[u8; KEY_LEN], data: &[u8]) -> [u8; 32] {
    *blake3::keyed_hash(key, data).as_bytes()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kdf_is_deterministic_for_a_salt() {
        let params = KdfParams::fast_for_tests();
        let a = params.derive_kek("correct horse battery staple").unwrap();
        let b = params.derive_kek("correct horse battery staple").unwrap();
        assert_eq!(*a, *b);
        let c = params.derive_kek("something else").unwrap();
        assert_ne!(*a, *c);
    }

    #[test]
    fn hkdf_subkeys_are_distinct() {
        let master = [7u8; 32];
        let db = hkdf_derive(&master, b"jidar/db-key/v1");
        let wrap = hkdf_derive(&master, b"jidar/wrap-key/v1");
        let meta = hkdf_derive(&master, b"jidar/meta-key/v1");
        assert_ne!(*db, *wrap);
        assert_ne!(*wrap, *meta);
        assert_eq!(*db, *hkdf_derive(&master, b"jidar/db-key/v1"));
    }

    #[test]
    fn aead_round_trip_and_tamper_detection() {
        let key = random_key();
        let bound = aad(&[b"jidar.test.v1", b"row-1"]);
        let ct = aead_encrypt(&key, &bound, b"secret").unwrap();
        let pt = aead_decrypt(&key, &bound, &ct).unwrap();
        assert_eq!(&pt[..], b"secret");

        // Wrong AAD fails closed.
        assert!(aead_decrypt(&key, &aad(&[b"jidar.test.v1", b"row-2"]), &ct).is_err());
        // Tampering any ciphertext byte fails.
        let mut tampered = ct.clone();
        let last = tampered.len() - 1;
        tampered[last] ^= 0x01;
        assert!(aead_decrypt(&key, &bound, &tampered).is_err());
        // Wrong key fails.
        let other = random_key();
        assert!(aead_decrypt(&other, &bound, &ct).is_err());
    }

    #[test]
    fn aead_uses_a_fresh_nonce_each_time() {
        let key = random_key();
        let a = aead_encrypt(&key, b"aad", b"same").unwrap();
        let b = aead_encrypt(&key, b"aad", b"same").unwrap();
        assert_ne!(a[..NONCE_LEN], b[..NONCE_LEN]);
        assert_ne!(a, b);
    }

    #[test]
    fn calibration_returns_valid_params() {
        let params = calibrate_kdf(0.05);
        assert_eq!(params.version, KDF_PARAMS_VERSION);
        assert_eq!(params.salt.len(), SALT_LEN);
        assert!(params.m_cost >= 8 * params.p_cost);
        assert!(params.derive_kek("x").is_ok());
    }
}

/// Decodes a lowercase or uppercase hex string into bytes.
pub fn hex_decode(input: &str) -> crate::error::Result<Vec<u8>> {
    let trimmed = input.trim();
    if trimmed.len() % 2 != 0 {
        return Err(crate::error::JidarError::Crypto("invalid hex".into()));
    }
    let bytes = trimmed.as_bytes();
    let mut out = Vec::with_capacity(bytes.len() / 2);
    let mut i = 0;
    while i < bytes.len() {
        let hi = (bytes[i] as char)
            .to_digit(16)
            .ok_or_else(|| crate::error::JidarError::Crypto("invalid hex".into()))?;
        let lo = (bytes[i + 1] as char)
            .to_digit(16)
            .ok_or_else(|| crate::error::JidarError::Crypto("invalid hex".into()))?;
        out.push(((hi << 4) | lo) as u8);
        i += 2;
    }
    Ok(out)
}
