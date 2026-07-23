//! Durable job lease model. Persistence uses `FOR UPDATE SKIP LOCKED` in SQL.

#![forbid(unsafe_code)]

use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use thiserror::Error;
use uuid::Uuid;

/// Job kind: regenerate missing reconciliation suggestions for one org.
pub const JOB_RECONCILE_ORG: &str = "reconcile_org";

/// Job kind: parse/commit a bank import from stored (or inline) bytes.
pub const JOB_BANK_IMPORT_PARSE: &str = "bank_import.parse";

/// Job kind: incremental KSeF sync for one organization (Gate A live path).
pub const JOB_KSEF_SYNC: &str = "ksef.sync";

/// Job kind: organization privacy export (invoice summaries + settlements).
pub const JOB_ORG_EXPORT: &str = "org.export";

/// Default max attempts before a job is dead-lettered.
pub const DEFAULT_MAX_ATTEMPTS: u32 = 8;

/// Backoff base (seconds). Delay before retry after attempt *n* uses full jitter
/// over `[0, min(cap, base * 2^(n-1))]`.
pub const BACKOFF_BASE_SECS: u64 = 5;

/// Backoff hard cap (15 minutes).
pub const BACKOFF_CAP_SECS: u64 = 15 * 60;

/// Full-jitter exponential backoff delay in seconds.
///
/// `jitter_unit` must be in `[0.0, 1.0]` (caller supplies randomness).
/// `attempt` is the 1-based attempt that just failed.
pub fn backoff_delay_secs(attempt: u32, jitter_unit: f64) -> u64 {
    let attempt = attempt.max(1);
    let exp = (BACKOFF_BASE_SECS as f64) * 2f64.powi((attempt - 1) as i32);
    let capped = exp.min(BACKOFF_CAP_SECS as f64);
    let unit = jitter_unit.clamp(0.0, 1.0);
    (capped * unit).floor() as u64
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JobState {
    Pending,
    Running,
    WaitingExternal,
    RetryScheduled,
    Completed,
    DeadLettered,
    Cancelled,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Job {
    pub id: Uuid,
    pub kind: String,
    pub payload: Value,
    pub state: JobState,
    pub idempotency_key: String,
    pub attempt: u32,
    pub lease_owner: Option<String>,
    pub lease_expires_at: Option<DateTime<Utc>>,
    pub run_after: DateTime<Utc>,
    pub last_error: Option<String>,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum LeaseError {
    #[error("job not claimable")]
    NotClaimable,
    #[error("lease held by {0}")]
    HeldBy(String),
}

/// In-memory lease table for unit tests of claim/expiry/retry semantics.
#[derive(Debug, Default)]
pub struct MemoryJobQueue {
    jobs: Vec<Job>,
    max_attempts: u32,
}

impl MemoryJobQueue {
    pub fn with_max_attempts(max_attempts: u32) -> Self {
        Self {
            jobs: Vec::new(),
            max_attempts,
        }
    }

    pub fn insert(&mut self, kind: &str, payload: Value, idempotency_key: &str) -> Job {
        if let Some(existing) = self
            .jobs
            .iter()
            .find(|j| j.idempotency_key == idempotency_key)
        {
            return existing.clone();
        }
        let now = Utc::now();
        let job = Job {
            id: Uuid::new_v4(),
            kind: kind.into(),
            payload,
            state: JobState::Pending,
            idempotency_key: idempotency_key.into(),
            attempt: 0,
            lease_owner: None,
            lease_expires_at: None,
            run_after: now,
            last_error: None,
        };
        self.jobs.push(job.clone());
        job
    }

    pub fn claim_next(
        &mut self,
        worker: &str,
        now: DateTime<Utc>,
        lease_for: Duration,
    ) -> Option<Job> {
        for job in &mut self.jobs {
            let expired = job.lease_expires_at.map(|t| t <= now).unwrap_or(true);
            let due = job.run_after <= now;
            let claimable = (matches!(job.state, JobState::Pending | JobState::RetryScheduled)
                && due)
                || (job.state == JobState::Running && expired);
            if claimable {
                job.state = JobState::Running;
                job.attempt += 1;
                job.lease_owner = Some(worker.into());
                job.lease_expires_at = Some(now + lease_for);
                return Some(job.clone());
            }
        }
        None
    }

    pub fn complete(&mut self, id: Uuid) {
        if let Some(job) = self.jobs.iter_mut().find(|j| j.id == id) {
            job.state = JobState::Completed;
            job.lease_owner = None;
            job.lease_expires_at = None;
            job.last_error = None;
        }
    }

    /// Schedule retry with full-jitter backoff, or dead-letter when exhausted.
    pub fn fail(
        &mut self,
        id: Uuid,
        now: DateTime<Utc>,
        error: &str,
        jitter_unit: f64,
    ) -> Option<JobState> {
        let max_attempts = if self.max_attempts == 0 {
            DEFAULT_MAX_ATTEMPTS
        } else {
            self.max_attempts
        };
        let job = self.jobs.iter_mut().find(|j| j.id == id)?;
        job.lease_owner = None;
        job.lease_expires_at = None;
        job.last_error = Some(error.into());
        if job.attempt >= max_attempts {
            job.state = JobState::DeadLettered;
        } else {
            let delay = backoff_delay_secs(job.attempt, jitter_unit);
            job.state = JobState::RetryScheduled;
            job.run_after = now + Duration::seconds(delay as i64);
        }
        Some(job.state)
    }

    /// Requeue a dead-lettered job as pending (attempt reset).
    pub fn requeue(&mut self, id: Uuid, now: DateTime<Utc>) -> bool {
        let Some(job) = self.jobs.iter_mut().find(|j| j.id == id) else {
            return false;
        };
        if job.state != JobState::DeadLettered {
            return false;
        }
        job.state = JobState::Pending;
        job.attempt = 0;
        job.run_after = now;
        job.last_error = None;
        job.lease_owner = None;
        job.lease_expires_at = None;
        true
    }

    pub fn get(&self, id: Uuid) -> Option<&Job> {
        self.jobs.iter().find(|j| j.id == id)
    }

    pub fn dead_letters(&self) -> Vec<&Job> {
        self.jobs
            .iter()
            .filter(|j| j.state == JobState::DeadLettered)
            .collect()
    }
}

/// Pure handler bookkeeping used by unit tests (no I/O).
#[derive(Debug, Default)]
pub struct IdempotentHandlerLedger {
    /// Keys already applied successfully.
    applied: std::collections::BTreeSet<String>,
}

impl IdempotentHandlerLedger {
    pub fn apply(&mut self, idempotency_key: &str) -> bool {
        self.applied.insert(idempotency_key.into())
    }

    pub fn was_applied(&self, idempotency_key: &str) -> bool {
        self.applied.contains(idempotency_key)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn expired_lease_is_claimed_by_another_worker() {
        let mut queue = MemoryJobQueue::default();
        let job = queue.insert(JOB_RECONCILE_ORG, json!({}), "idem-1");
        let t0 = Utc::now();
        let claimed = queue
            .claim_next("worker-a", t0, Duration::seconds(1))
            .unwrap();
        assert_eq!(claimed.id, job.id);
        let later = t0 + Duration::seconds(2);
        let reclaimed = queue
            .claim_next("worker-b", later, Duration::seconds(30))
            .unwrap();
        assert_eq!(reclaimed.id, job.id);
        assert_eq!(reclaimed.lease_owner.as_deref(), Some("worker-b"));
    }

    #[test]
    fn idempotency_key_deduplicates_insert() {
        let mut queue = MemoryJobQueue::default();
        let a = queue.insert(JOB_RECONCILE_ORG, json!({}), "same");
        let b = queue.insert(JOB_RECONCILE_ORG, json!({}), "same");
        assert_eq!(a.id, b.id);
        assert_eq!(queue.jobs.len(), 1);
    }

    #[test]
    fn handler_ledger_is_idempotent() {
        let mut ledger = IdempotentHandlerLedger::default();
        assert!(ledger.apply("reconcile:org-1"));
        assert!(!ledger.apply("reconcile:org-1"));
        assert!(ledger.was_applied("reconcile:org-1"));
        assert!(!ledger.was_applied("reconcile:org-2"));
    }

    #[test]
    fn claim_complete_cycle_leaves_job_done() {
        let mut queue = MemoryJobQueue::default();
        let job = queue.insert(JOB_BANK_IMPORT_PARSE, json!({"n": 1}), "parse-1");
        let claimed = queue
            .claim_next("w1", Utc::now(), Duration::seconds(30))
            .unwrap();
        assert_eq!(claimed.id, job.id);
        queue.complete(job.id);
        assert_eq!(queue.get(job.id).unwrap().state, JobState::Completed);
        assert!(queue
            .claim_next("w2", Utc::now(), Duration::seconds(30))
            .is_none());
    }

    #[test]
    fn backoff_is_full_jitter_capped() {
        assert_eq!(backoff_delay_secs(1, 0.0), 0);
        assert_eq!(backoff_delay_secs(1, 1.0), BACKOFF_BASE_SECS);
        assert_eq!(backoff_delay_secs(2, 1.0), BACKOFF_BASE_SECS * 2);
        assert_eq!(backoff_delay_secs(3, 1.0), BACKOFF_BASE_SECS * 4);
        // 5 * 2^11 = 10240 > 900 → cap
        assert_eq!(backoff_delay_secs(12, 1.0), BACKOFF_CAP_SECS);
        assert_eq!(backoff_delay_secs(12, 0.5), BACKOFF_CAP_SECS / 2);
    }

    #[test]
    fn retry_then_success_after_run_after() {
        let mut queue = MemoryJobQueue::with_max_attempts(3);
        let job = queue.insert(JOB_RECONCILE_ORG, json!({}), "retry-ok");
        let t0 = Utc::now();
        let claimed = queue.claim_next("w", t0, Duration::seconds(30)).unwrap();
        assert_eq!(claimed.attempt, 1);
        let state = queue.fail(job.id, t0, "boom", 1.0).unwrap();
        assert_eq!(state, JobState::RetryScheduled);
        let due = queue.get(job.id).unwrap().run_after;
        assert_eq!(due, t0 + Duration::seconds(BACKOFF_BASE_SECS as i64));

        // Not due yet.
        assert!(queue
            .claim_next("w", t0 + Duration::seconds(1), Duration::seconds(30))
            .is_none());

        let again = queue.claim_next("w", due, Duration::seconds(30)).unwrap();
        assert_eq!(again.attempt, 2);
        queue.complete(job.id);
        assert_eq!(queue.get(job.id).unwrap().state, JobState::Completed);
    }

    #[test]
    fn exhaust_attempts_dead_letters_then_requeue() {
        let mut queue = MemoryJobQueue::with_max_attempts(2);
        let job = queue.insert(JOB_RECONCILE_ORG, json!({}), "poison");
        let t0 = Utc::now();

        queue.claim_next("w", t0, Duration::seconds(30)).unwrap();
        assert_eq!(
            queue.fail(job.id, t0, "e1", 0.0).unwrap(),
            JobState::RetryScheduled
        );

        let due = queue.get(job.id).unwrap().run_after;
        queue.claim_next("w", due, Duration::seconds(30)).unwrap();
        assert_eq!(
            queue.fail(job.id, due, "e2", 0.0).unwrap(),
            JobState::DeadLettered
        );
        assert_eq!(queue.dead_letters().len(), 1);

        assert!(queue.requeue(job.id, due));
        assert_eq!(queue.get(job.id).unwrap().state, JobState::Pending);
        assert_eq!(queue.get(job.id).unwrap().attempt, 0);
        assert!(queue.dead_letters().is_empty());
    }
}
