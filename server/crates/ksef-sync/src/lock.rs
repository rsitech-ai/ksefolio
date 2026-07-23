//! Advisory-lock workflow model for per-context sync (unit-tested with fixtures).
//!
//! ponytail: in-memory lock table for unit tests; PostgreSQL `pg_advisory_xact_lock`
//! is the production upgrade path via persistence.

use crate::checkpoint::SubjectRole;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use thiserror::Error;
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AdvisoryLockKey {
    pub organization_id: Uuid,
    pub ksef_context_id: Uuid,
    pub subject_role: SubjectRole,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum SyncLockError {
    #[error("lock already held by {holder}")]
    Contended { holder: String },
}

#[derive(Debug, Default)]
pub struct InMemoryAdvisoryLocks {
    inner: Arc<Mutex<HashMap<AdvisoryLockKey, String>>>,
}

pub struct AdvisoryLockGuard {
    locks: InMemoryAdvisoryLocks,
    key: AdvisoryLockKey,
}

impl InMemoryAdvisoryLocks {
    pub fn try_acquire(
        &self,
        key: AdvisoryLockKey,
        holder: impl Into<String>,
    ) -> Result<AdvisoryLockGuard, SyncLockError> {
        let holder = holder.into();
        let mut map = self.inner.lock().expect("lock poisoned");
        if let Some(existing) = map.get(&key) {
            return Err(SyncLockError::Contended {
                holder: existing.clone(),
            });
        }
        map.insert(key.clone(), holder);
        Ok(AdvisoryLockGuard {
            locks: Self {
                inner: Arc::clone(&self.inner),
            },
            key,
        })
    }
}

impl Drop for AdvisoryLockGuard {
    fn drop(&mut self) {
        if let Ok(mut map) = self.locks.inner.lock() {
            map.remove(&self.key);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn advisory_lock_is_exclusive_per_role() {
        let locks = InMemoryAdvisoryLocks::default();
        let key = AdvisoryLockKey {
            organization_id: Uuid::nil(),
            ksef_context_id: Uuid::from_u128(1),
            subject_role: SubjectRole::Buyer,
        };
        let _guard = locks.try_acquire(key.clone(), "worker-a").unwrap();
        assert!(matches!(
            locks.try_acquire(key, "worker-b"),
            Err(SyncLockError::Contended { .. })
        ));
    }

    #[test]
    fn different_roles_do_not_contend() {
        let locks = InMemoryAdvisoryLocks::default();
        let org = Uuid::nil();
        let ctx = Uuid::from_u128(2);
        let _a = locks
            .try_acquire(
                AdvisoryLockKey {
                    organization_id: org,
                    ksef_context_id: ctx,
                    subject_role: SubjectRole::Seller,
                },
                "worker-a",
            )
            .unwrap();
        let _b = locks
            .try_acquire(
                AdvisoryLockKey {
                    organization_id: org,
                    ksef_context_id: ctx,
                    subject_role: SubjectRole::Buyer,
                },
                "worker-b",
            )
            .unwrap();
    }
}
