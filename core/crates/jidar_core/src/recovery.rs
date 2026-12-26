use bip39::{Language, Mnemonic};

use crate::crypto::random_bytes;
use crate::error::{JidarError, Result};

/// The recovery phrase shown once at vault creation: 24 BIP39 words (256 bits).
#[derive(Clone)]
pub struct RecoveryPhrase(zeroize::Zeroizing<String>);

impl RecoveryPhrase {
    /// Generates a fresh 24-word phrase from OS entropy.
    pub fn generate() -> Result<Self> {
        let entropy = zeroize::Zeroizing::new(random_bytes(32));
        let mnemonic = Mnemonic::from_entropy_in(Language::English, &entropy)
            .map_err(|e| JidarError::Crypto(format!("recovery phrase generation failed: {e}")))?;
        Ok(Self(zeroize::Zeroizing::new(mnemonic.to_string())))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// Collapses runs of whitespace and lowercases, so a phrase pasted with
    /// line breaks, tabs or capitals validates and derives the same key.
    pub fn normalize(phrase: &str) -> zeroize::Zeroizing<String> {
        let mut out = zeroize::Zeroizing::new(String::new());
        for (i, word) in phrase.split_whitespace().enumerate() {
            if i > 0 {
                out.push(' ');
            }
            out.extend(word.chars().flat_map(|c| c.to_lowercase()));
        }
        out
    }

    /// Validates the phrase (BIP39 checksum, 24 words) and returns its 256-bit entropy.
    pub fn validate(phrase: &str) -> Result<[u8; 32]> {
        let normalized = Self::normalize(phrase);
        if normalized.split(' ').count() != 24 {
            return Err(JidarError::InvalidRecoveryPhrase);
        }
        let mnemonic = Mnemonic::parse_in_normalized(Language::English, &normalized)
            .map_err(|_| JidarError::InvalidRecoveryPhrase)?;
        let entropy = zeroize::Zeroizing::new(mnemonic.to_entropy());
        if entropy.len() != 32 {
            return Err(JidarError::InvalidRecoveryPhrase);
        }
        let mut out = [0u8; 32];
        out.copy_from_slice(&entropy);
        Ok(out)
    }
}

impl std::fmt::Display for RecoveryPhrase {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::fmt::Debug for RecoveryPhrase {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("RecoveryPhrase(<redacted>)")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_24_valid_words() {
        let phrase = RecoveryPhrase::generate().unwrap();
        assert_eq!(phrase.as_str().split(' ').count(), 24);
        let entropy = RecoveryPhrase::validate(phrase.as_str()).unwrap();
        assert_eq!(entropy.len(), 32);
    }

    #[test]
    fn rejects_bad_phrases() {
        assert!(matches!(
            RecoveryPhrase::validate(""),
            Err(JidarError::InvalidRecoveryPhrase)
        ));
        let phrase = RecoveryPhrase::generate().unwrap();
        let mut words: Vec<&str> = phrase.as_str().split(' ').collect();
        words[23] = "abandon";
        let mut bad = words.join(" ");
        if RecoveryPhrase::validate(&bad).is_ok() {
            words[23] = "zoo";
            bad = words.join(" ");
            if RecoveryPhrase::validate(&bad).is_ok() {
                // Replacing with any other word must fail unless the checksum happened to match.
                words[22] = "abandon";
                bad = words.join(" ");
            }
        }
        assert!(RecoveryPhrase::validate(&bad).is_err());
    }

    #[test]
    fn debug_does_not_leak_words() {
        let phrase = RecoveryPhrase::generate().unwrap();
        let debug = format!("{phrase:?}");
        assert!(debug.contains("redacted"));
        assert!(!debug.contains(phrase.as_str()));
    }
}
