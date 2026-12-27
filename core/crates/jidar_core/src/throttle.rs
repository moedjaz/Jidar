//! In-memory per-vault unlock throttling.
//!
//! Failed unlocks are counted per vault path and, after a small number of free
//! attempts, the next attempt is refused until a short cool-down has passed.
//! The state is process-local: Argon2id remains the real cost factor, this only
//! slows down interactive guessing through the app.

use std::collections::HashMap;
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use crate::error::{JidarError, Result};

/// Failed unlocks allowed before the first cool-down.
pub const FREE_ATTEMPTS: u32 = 5;
/// Cool-down ceiling.
pub const MAX_DELAY_SECS: u64 = 30;

#[derive(Debug)]
struct Entry {
    failures: u32,
    locked_until: Option<Instant>,
}

/// Cool-down required after `failures` consecutive failed unlocks.
pub fn delay_after(failures: u32) -> Duration {
    let secs = match failures {
        0..=4 => 0,
        5 => 5,
        6 => 10,
        7 => 20,
        _ => MAX_DELAY_SECS,
    };
    Duration::from_secs(secs)
}

/// Throttle state machine, testable with an explicit clock.
#[derive(Default)]
pub struct Throttle {
    entries: HashMap<String, Entry>,
}

impl Throttle {
    /// Refuses the attempt while the cool-down for `key` is still running.
    pub fn check(&mut self, key: &str, now: Instant) -> Result<()> {
        match self.entries.get(key) {
            Some(entry) => match entry.locked_until {
                Some(until) if now < until => {
                    let remaining = until.duration_since(now).as_secs_f64().ceil() as u64;
                    Err(JidarError::TooManyAttempts(remaining.max(1)))
                }
                _ => Ok(()),
            },
            None => Ok(()),
        }
    }

    /// Records a failed attempt and starts a cool-down when due.
    pub fn record_failure(&mut self, key: &str, now: Instant) {
        let entry = self.entries.entry(key.to_string()).or_insert(Entry {
            failures: 0,
            locked_until: None,
        });
        entry.failures = entry.failures.saturating_add(1);
        let delay = delay_after(entry.failures);
        entry.locked_until = if delay.is_zero() {
            None
        } else {
            Some(now + delay)
        };
    }

    /// Clears the failure counter after a successful unlock.
    pub fn record_success(&mut self, key: &str) {
        self.entries.remove(key);
    }

    /// Current consecutive failure count for `key`.
    pub fn failures(&self, key: &str) -> u32 {
        self.entries.get(key).map(|e| e.failures).unwrap_or(0)
    }
}

/// Normalises a vault path into a throttle key (case-insensitive on Windows).
pub fn key(path: &Path) -> String {
    let normalised = path
        .to_string_lossy()
        .trim_end_matches(['/', '\\'])
        .to_string();
    if cfg!(windows) {
        normalised.to_lowercase()
    } else {
        normalised
    }
}

fn shared() -> &'static Mutex<Throttle> {
    static STATE: OnceLock<Mutex<Throttle>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(Throttle::default()))
}

fn with_state<T>(f: impl FnOnce(&mut Throttle) -> T) -> T {
    match shared().lock() {
        Ok(mut guard) => f(&mut guard),
        Err(poisoned) => f(&mut poisoned.into_inner()),
    }
}

/// Refuses the attempt while the process-wide cool-down for `key` is active.
pub fn check(key: &str) -> Result<()> {
    let now = Instant::now();
    with_state(|t| t.check(key, now))
}

/// Records a failed unlock for `key`.
pub fn record_failure(key: &str) {
    let now = Instant::now();
    with_state(|t| t.record_failure(key, now))
}

/// Clears the failure counter for `key`.
pub fn record_success(key: &str) {
    with_state(|t| t.record_success(key))
}

/// Resets all throttle state (used by tests).
pub fn clear() {
    with_state(|t| t.entries.clear())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allows_some_attempts_then_locks_with_growing_delays() {
        let mut t = Throttle::default();
        let start = Instant::now();
        for i in 1..=4 {
            t.check("v", start).unwrap();
            t.record_failure("v", start);
            assert_eq!(t.failures("v"), i);
        }
        t.check("v", start).unwrap();

        t.record_failure("v", start);
        assert_eq!(t.failures("v"), 5);
        match t.check("v", start) {
            Err(JidarError::TooManyAttempts(secs)) => assert_eq!(secs, 5),
            other => panic!("expected lockout, got {other:?}"),
        }
        t.check("v", start + Duration::from_secs(4)).unwrap_err();
        t.check("v", start + Duration::from_secs(5)).unwrap();

        let later = start + Duration::from_secs(5);
        t.record_failure("v", later);
        assert_eq!(t.failures("v"), 6);
        t.check("v", later + Duration::from_secs(9)).unwrap_err();
        t.check("v", later + Duration::from_secs(10)).unwrap();

        let later2 = later + Duration::from_secs(10);
        t.record_failure("v", later2);
        t.check("v", later2 + Duration::from_secs(19)).unwrap_err();
        t.check("v", later2 + Duration::from_secs(20)).unwrap();

        let later3 = later2 + Duration::from_secs(20);
        t.record_failure("v", later3);
        assert_eq!(delay_after(8), Duration::from_secs(MAX_DELAY_SECS));
        t.check("v", later3 + Duration::from_secs(29)).unwrap_err();
        t.check("v", later3 + Duration::from_secs(30)).unwrap();
    }

    #[test]
    fn success_resets_and_vaults_are_independent() {
        let mut t = Throttle::default();
        let now = Instant::now();
        for _ in 0..6 {
            t.record_failure("a", now);
        }
        assert!(t.check("a", now).is_err());
        assert!(t.check("b", now).is_ok());
        t.record_success("a");
        assert_eq!(t.failures("a"), 0);
        assert!(t.check("a", now).is_ok());
    }

    #[test]
    fn key_normalises_trailing_separators() {
        let a = key(Path::new("C:/vaults/main/"));
        let b = key(Path::new("C:/vaults/main"));
        assert_eq!(a, b);
        if cfg!(windows) {
            assert_eq!(a, a.to_lowercase());
        }
    }
}
