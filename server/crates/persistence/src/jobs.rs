//! Durable job enqueue + worker handlers (lease claim lives here).

use chrono::NaiveDate;
use ksefolio_domain::{CurrencyCode, Money};
use ksefolio_job_runner::{
    backoff_delay_secs, JobState, DEFAULT_MAX_ATTEMPTS, JOB_BANK_IMPORT_PARSE, JOB_KSEF_SYNC,
    JOB_ORG_EXPORT, JOB_RECONCILE_ORG,
};
use ksefolio_reconciliation::{
    InvoiceCandidate, ReconciliationEngine, ReconciliationInput, ENGINE_VERSION,
};
use rand::Rng;
use rust_decimal::Decimal;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{Db, PersistenceError, Result};

/// A job row claimed under a worker lease.
#[derive(Debug, Clone)]
pub struct ClaimedJob {
    pub id: Uuid,
    pub kind: String,
    pub payload: Value,
    pub attempt: i32,
}

/// Unsupported kinds are permanent failures and must dead-letter immediately.
pub fn max_attempts_for_job_kind(kind: &str) -> u32 {
    match kind {
        JOB_RECONCILE_ORG | JOB_BANK_IMPORT_PARSE | JOB_KSEF_SYNC | JOB_ORG_EXPORT => {
            DEFAULT_MAX_ATTEMPTS
        }
        _ => 1,
    }
}

impl Db {
    /// Insert a job; unique `(organization_id, kind, idempotency_key)` makes
    /// retries idempotent without allowing one tenant to move another's row.
    pub async fn enqueue_job(
        &self,
        organization_id: Uuid,
        kind: &str,
        payload: Value,
        idempotency_key: &str,
    ) -> Result<Uuid> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            r#"
            insert into jobs (organization_id, kind, payload, state, idempotency_key, run_after)
            values ($1, $2, $3, 'pending', $4, now())
            on conflict (organization_id, kind, idempotency_key) do update
                set payload = excluded.payload
            returning id
            "#,
        )
        .bind(organization_id)
        .bind(kind)
        .bind(&payload)
        .bind(idempotency_key)
        .fetch_one(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(row.get("id"))
    }

    /// Claim next due `pending` / `retry_scheduled`, or an expired `running` lease.
    pub async fn claim_next_job(
        &self,
        worker_id: &str,
        lease_seconds: i64,
    ) -> Result<Option<ClaimedJob>> {
        let lease_seconds = lease_seconds.max(1);
        let mut tx = self.worker_tx().await?;
        let row = sqlx::query(
            r#"
            update jobs
               set state = 'running',
                   lease_owner = $1,
                   lease_expires_at = now() + make_interval(secs => $2),
                   attempt = attempt + 1,
                   updated_at = now()
             where id = (
                select id from jobs
                 where (state = 'pending' and run_after <= now())
                    or (state = 'retry_scheduled' and run_after <= now())
                    or (state = 'running' and lease_expires_at <= now())
                 order by created_at
                 for update skip locked
                 limit 1
             )
            returning id, kind, payload, attempt
            "#,
        )
        .bind(worker_id)
        .bind(lease_seconds as f64)
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;

        Ok(row.map(|row| ClaimedJob {
            id: row.get("id"),
            kind: row.get("kind"),
            payload: row.get("payload"),
            attempt: row.get("attempt"),
        }))
    }

    /// Extend a live lease when the caller still owns the current attempt.
    ///
    /// Returns `false` when the lease expired, was reclaimed, or the job is no
    /// longer running. Callers must stop processing on `false`.
    pub async fn renew_job_lease(
        &self,
        job_id: Uuid,
        worker_id: &str,
        attempt: i32,
        lease_seconds: i64,
    ) -> Result<bool> {
        let mut tx = self.worker_tx().await?;
        let result = sqlx::query(
            r#"
            update jobs
               set lease_expires_at = now() + make_interval(secs => $4),
                   updated_at = now()
             where id = $1
               and state = 'running'
               and lease_owner = $2
               and attempt = $3
               and lease_expires_at > now()
            "#,
        )
        .bind(job_id)
        .bind(worker_id)
        .bind(attempt)
        .bind(lease_seconds.max(1) as f64)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(result.rows_affected() == 1)
    }

    pub async fn complete_job(&self, job_id: Uuid, worker_id: &str, attempt: i32) -> Result<()> {
        let mut tx = self.worker_tx().await?;
        let completed = sqlx::query(
            r#"
            update jobs
               set state = 'completed',
                   lease_owner = null,
                   lease_expires_at = null,
                   last_error = null,
                   updated_at = now()
             where id = $1
               and state = 'running'
               and lease_owner = $2
               and attempt = $3
               and lease_expires_at > now()
            "#,
        )
        .bind(job_id)
        .bind(worker_id)
        .bind(attempt)
        .execute(&mut *tx)
        .await?;
        if completed.rows_affected() != 1 {
            return Err(PersistenceError::Conflict);
        }
        sqlx::query(
            r#"
            insert into job_attempts (job_id, attempt, worker_id, finished_at, success)
            values ($1, $2, $3, now(), true)
            on conflict (job_id, attempt) do update
                set finished_at = excluded.finished_at,
                    success = true,
                    error_safe = null,
                    worker_id = excluded.worker_id
            "#,
        )
        .bind(job_id)
        .bind(attempt)
        .bind(worker_id)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    /// Record failure: `retry_scheduled` with full-jitter backoff, or `dead_lettered`.
    pub async fn fail_job(
        &self,
        job_id: Uuid,
        worker_id: &str,
        attempt: i32,
        error_safe: &str,
    ) -> Result<JobState> {
        self.fail_job_with_max(job_id, worker_id, attempt, error_safe, DEFAULT_MAX_ATTEMPTS)
            .await
    }

    pub async fn fail_job_with_max(
        &self,
        job_id: Uuid,
        worker_id: &str,
        attempt: i32,
        error_safe: &str,
        max_attempts: u32,
    ) -> Result<JobState> {
        let safe = truncate_error(error_safe);
        let dead = (attempt as u32) >= max_attempts.max(1);
        let state = if dead {
            JobState::DeadLettered
        } else {
            JobState::RetryScheduled
        };
        let state_str = match state {
            JobState::DeadLettered => "dead_lettered",
            JobState::RetryScheduled => "retry_scheduled",
            _ => unreachable!(),
        };
        let delay_secs = if dead {
            0u64
        } else {
            let jitter: f64 = rand::thread_rng().gen();
            backoff_delay_secs(attempt as u32, jitter)
        };

        let mut tx = self.worker_tx().await?;
        let failed = sqlx::query(
            r#"
            update jobs
               set state = $4,
                   lease_owner = null,
                   lease_expires_at = null,
                   last_error = $5,
                   run_after = case
                       when $4 = 'retry_scheduled'
                       then now() + make_interval(secs => $6)
                       else run_after
                   end,
                   updated_at = now()
             where id = $1
               and state = 'running'
               and lease_owner = $2
               and attempt = $3
               and lease_expires_at > now()
            "#,
        )
        .bind(job_id)
        .bind(worker_id)
        .bind(attempt)
        .bind(state_str)
        .bind(&safe)
        .bind(delay_secs as f64)
        .execute(&mut *tx)
        .await?;
        if failed.rows_affected() != 1 {
            return Err(PersistenceError::Conflict);
        }

        sqlx::query(
            r#"
            insert into job_attempts (job_id, attempt, worker_id, finished_at, success, error_safe)
            values ($1, $2, $3, now(), false, $4)
            on conflict (job_id, attempt) do update
                set finished_at = excluded.finished_at,
                    success = false,
                    error_safe = excluded.error_safe,
                    worker_id = excluded.worker_id
            "#,
        )
        .bind(job_id)
        .bind(attempt)
        .bind(worker_id)
        .bind(&safe)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(state)
    }

    /// Cursor page of dead-lettered jobs for one organization (RLS + column).
    pub async fn list_dead_letter_jobs(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
    ) -> Result<(Vec<Value>, Option<String>)> {
        let after = cursor
            .map(Uuid::parse_str)
            .transpose()
            .map_err(|_| PersistenceError::InvalidRequest("invalid cursor".into()))?
            .unwrap_or(Uuid::nil());
        let limit = limit.clamp(1, 200);
        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            r#"
            select id, kind, payload, attempt, last_error, created_at, updated_at
              from jobs
             where state = 'dead_lettered'
               and organization_id = $1
               and id > $2
             order by id
             limit $3
            "#,
        )
        .bind(organization_id)
        .bind(after)
        .bind(limit + 1)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let mut next_cursor = None;
        let mut jobs = Vec::new();
        for (idx, row) in rows.into_iter().enumerate() {
            let id: Uuid = row.get("id");
            if idx as i64 >= limit {
                next_cursor = Some(id.to_string());
                break;
            }
            let created_at: chrono::DateTime<chrono::Utc> = row.get("created_at");
            let updated_at: chrono::DateTime<chrono::Utc> = row.get("updated_at");
            jobs.push(json!({
                "id": id.to_string(),
                "kind": row.get::<String, _>("kind"),
                "payload": row.get::<Value, _>("payload"),
                "attempt": row.get::<i32, _>("attempt"),
                "lastError": row.get::<Option<String>, _>("last_error"),
                "createdAt": created_at.to_rfc3339(),
                "updatedAt": updated_at.to_rfc3339(),
            }));
        }
        Ok((jobs, next_cursor))
    }

    /// Move a dead-lettered job back to `pending` if it belongs to the org.
    /// Same `Idempotency-Key` replays the stored response without mutating again.
    pub async fn requeue_dead_letter_job(
        &self,
        organization_id: Uuid,
        job_id: Uuid,
        idempotency_key: &str,
        actor_user_id: Option<Uuid>,
    ) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;

        if let Some(row) = sqlx::query(
            "select result_body from job_requeue_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?
        {
            return Ok(row.get("result_body"));
        }

        let row = sqlx::query(
            r#"
            update jobs
               set state = 'pending',
                   attempt = 0,
                   run_after = now(),
                   last_error = null,
                   lease_owner = null,
                   lease_expires_at = null,
                   updated_at = now()
             where id = $1
               and state = 'dead_lettered'
               and organization_id = $2
            returning id, kind, payload, attempt, state, created_at, updated_at
            "#,
        )
        .bind(job_id)
        .bind(organization_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let created_at: chrono::DateTime<chrono::Utc> = row.get("created_at");
        let updated_at: chrono::DateTime<chrono::Utc> = row.get("updated_at");
        let body = json!({
            "id": row.get::<Uuid, _>("id").to_string(),
            "kind": row.get::<String, _>("kind"),
            "payload": row.get::<Value, _>("payload"),
            "attempt": row.get::<i32, _>("attempt"),
            "state": row.get::<String, _>("state"),
            "createdAt": created_at.to_rfc3339(),
            "updatedAt": updated_at.to_rfc3339(),
        });

        sqlx::query(
            "insert into job_requeue_commands
                (organization_id, idempotency_key, job_id, result_status, result_body)
             values ($1, $2, $3, 200, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(job_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        crate::audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            crate::audit::action::JOB_REQUEUE,
            "job",
            &job_id.to_string(),
            json!({ "state": "pending" }),
        )
        .await?;

        tx.commit().await?;
        Ok(body)
    }

    /// Dispatch a claimed job. Handlers are idempotent.
    pub async fn handle_job(&self, kind: &str, payload: &Value) -> Result<()> {
        match kind {
            JOB_RECONCILE_ORG => self.handle_reconcile_org(payload).await,
            JOB_BANK_IMPORT_PARSE => self.handle_bank_import_parse(payload).await,
            JOB_KSEF_SYNC => {
                self.handle_ksef_sync(payload).await?;
                Ok(())
            }
            JOB_ORG_EXPORT => match self.handle_org_export(payload).await {
                Ok(()) => Ok(()),
                Err(err) => {
                    if let (Ok(org), Ok(export_id)) = (
                        parse_uuid_field(payload, "organizationId"),
                        parse_uuid_field(payload, "exportId"),
                    ) {
                        let _ = self
                            .mark_org_export_failed(org, export_id, "export failed")
                            .await;
                    }
                    Err(err)
                }
            },
            _ => Err(PersistenceError::InvalidRequest(format!(
                "unknown job kind: {kind}"
            ))),
        }
    }

    /// Fill missing reconciliation suggestions for an organization.
    /// Idempotent: skips transactions that already have any suggestion rows.
    pub async fn handle_reconcile_org(&self, payload: &Value) -> Result<()> {
        let organization_id = parse_uuid_field(payload, "organizationId")?;
        let _ = self.generate_missing_suggestions(organization_id).await?;
        Ok(())
    }

    /// Async bank-import path. Payload: `contentBase64` or `objectKey` + metadata.
    pub async fn handle_bank_import_parse(&self, payload: &Value) -> Result<()> {
        let organization_id = parse_uuid_field(payload, "organizationId")?;
        let idempotency_key = payload
            .get("idempotencyKey")
            .and_then(|v| v.as_str())
            .ok_or_else(|| PersistenceError::InvalidRequest("idempotencyKey required".into()))?;
        let format_hint = payload
            .get("formatHint")
            .and_then(|v| v.as_str())
            .map(str::to_owned);
        let csv_profile_json = payload
            .get("csvProfileJson")
            .and_then(|v| v.as_str())
            .map(str::to_owned);

        let content = if let Some(b64) = payload.get("contentBase64").and_then(|v| v.as_str()) {
            use base64::Engine;
            base64::engine::general_purpose::STANDARD
                .decode(b64)
                .map_err(|_| PersistenceError::InvalidRequest("invalid contentBase64".into()))?
        } else if let Some(key) = payload.get("objectKey").and_then(|v| v.as_str()) {
            let store = self.object_store()?;
            store
                .get_bytes(key)
                .await
                .map_err(|e| PersistenceError::InvalidRequest(format!("object load failed: {e}")))?
        } else {
            return Err(PersistenceError::InvalidRequest(
                "contentBase64 or objectKey required".into(),
            ));
        };

        let _ = self
            .create_bank_import(
                organization_id,
                idempotency_key,
                format_hint.as_deref(),
                &content,
                csv_profile_json.as_deref(),
            )
            .await?;
        Ok(())
    }

    /// Generate suggestions for credit txs that have none yet.
    pub async fn generate_missing_suggestions(&self, organization_id: Uuid) -> Result<u32> {
        let mut tx = self.org_tx(organization_id).await?;
        let open_invoices = load_open_invoices_tx(&mut tx, organization_id).await?;
        let rows = sqlx::query(
            r#"
            select id, amount, currency, credit, remittance, counterparty_iban
              from bank_transactions
             where organization_id = $1
               and credit = true
               and available_amount > 0
               and not exists (
                   select 1 from reconciliation_suggestions s
                    where s.organization_id = $1
                      and s.bank_transaction_id = bank_transactions.id
               )
            "#,
        )
        .bind(organization_id)
        .fetch_all(&mut *tx)
        .await?;

        let engine = ReconciliationEngine::v1();
        let mut inserted = 0u32;
        for row in rows {
            let tx_id: Uuid = row.get("id");
            let amount: Decimal = row.get("amount");
            let currency: String = row.get("currency");
            let credit: bool = row.get("credit");
            let remittance: Option<String> = row.get("remittance");
            let counterparty_iban: Option<String> = row.get("counterparty_iban");
            let ccy = CurrencyCode::parse(&currency).map_err(|_| PersistenceError::NotFound)?;
            let input = ReconciliationInput {
                transaction_amount: Money::new(amount, ccy),
                transaction_credit: credit,
                remittance: remittance.as_deref(),
                counterparty_nip: None,
                counterparty_iban: counterparty_iban.as_deref(),
                invoices: &open_invoices,
            };
            let result = engine.evaluate(&input);
            for candidate in result.candidates.into_iter().take(5) {
                let features =
                    serde_json::to_value(&candidate.features).unwrap_or_else(|_| json!([]));
                sqlx::query(
                    "insert into reconciliation_suggestions
                        (organization_id, bank_transaction_id, invoice_id, engine_version,
                         confidence, features, status)
                     values ($1, $2, $3, $4, $5, $6, 'pending')",
                )
                .bind(organization_id)
                .bind(tx_id)
                .bind(candidate.invoice_id)
                .bind(ENGINE_VERSION)
                .bind(candidate.confidence)
                .bind(features)
                .execute(&mut *tx)
                .await?;
                inserted += 1;
            }
        }
        tx.commit().await?;
        Ok(inserted)
    }
}

fn truncate_error(error: &str) -> String {
    const MAX: usize = 1024;
    let mut out = error.chars().take(MAX).collect::<String>();
    if error.chars().count() > MAX {
        out.push('…');
    }
    out
}

fn parse_uuid_field(payload: &Value, field: &str) -> Result<Uuid> {
    let raw = payload
        .get(field)
        .and_then(|v| v.as_str())
        .ok_or_else(|| PersistenceError::InvalidRequest(format!("{field} required")))?;
    Uuid::parse_str(raw).map_err(|_| PersistenceError::InvalidRequest(format!("invalid {field}")))
}

async fn load_open_invoices_tx(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    organization_id: Uuid,
) -> Result<Vec<InvoiceCandidate>> {
    let rows = sqlx::query(
        "select id, invoice_number, ksef_number, counterparty_nip, open_amount, currency, issue_date
         from invoices
         where organization_id = $1
           and payment_state in ('unpaid', 'partiallyPaid', 'unverified')
           and open_amount > 0",
    )
    .bind(organization_id)
    .fetch_all(&mut **tx)
    .await?;

    let mut out = Vec::with_capacity(rows.len());
    for row in rows {
        let currency: String = row.get("currency");
        let amount: Decimal = row.get("open_amount");
        let ccy = CurrencyCode::parse(&currency).map_err(|_| PersistenceError::NotFound)?;
        let issue: NaiveDate = row.get("issue_date");
        out.push(InvoiceCandidate {
            id: row.get("id"),
            invoice_number: row.get("invoice_number"),
            ksef_number: row.get("ksef_number"),
            counterparty_nip: row.get("counterparty_nip"),
            open_amount: Money::new(amount, ccy),
            issue_date: issue.to_string(),
        });
    }
    Ok(out)
}
