//! KSeF sync run history + enqueue (`ksef.sync` jobs).
//!
//! Live path lives in `live_wire`. Without env/credentials the worker records
//! `skipped` / `no_credentials`. Gate A (live MF TEST) remains separate.

use chrono::{DateTime, Utc};
use ksefolio_job_runner::JOB_KSEF_SYNC;
use ksefolio_ksef_client::{HttpTransport, KsefEnvironment};
use ksefolio_ksef_sync::SubjectRole;
use ksefolio_ksef_xades::{KeyRef, SigningProvider};
use serde_json::{json, Value};
use sqlx::{Postgres, Row, Transaction};
use std::sync::Arc;
use uuid::Uuid;

use crate::audit;
use crate::{Db, PersistenceError, Result};

pub use crate::live_wire::try_execute_live_ksef_sync;

/// Stable skip reasons exposed on sync run rows.
pub mod skip_reason {
    pub const NO_CREDENTIALS: &str = "no_credentials";
}

/// Outcome before persistence updates the run row.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LiveSyncOutcome {
    Skipped {
        reason: &'static str,
    },
    Completed {
        hwm_after: Option<DateTime<Utc>>,
        error_quarantine_count: i32,
    },
    Failed {
        error_safe: String,
        error_quarantine_count: i32,
    },
}

/// Injected deps for mock-transport tests.
pub struct LiveSyncDeps {
    pub transport: Arc<dyn HttpTransport>,
    pub signing: Arc<dyn SigningProvider>,
    pub key_ref: KeyRef,
    pub nip: String,
    pub env: KsefEnvironment,
    pub subject_role: SubjectRole,
}

fn sync_run_json(row: &sqlx::postgres::PgRow) -> Value {
    let started_at: DateTime<Utc> = row.get("started_at");
    let finished_at: Option<DateTime<Utc>> = row.get("finished_at");
    let hwm_after: Option<DateTime<Utc>> = row.get("hwm_after");
    let job_id: Option<Uuid> = row.get("job_id");
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "organizationID": row.get::<Uuid, _>("organization_id").to_string(),
        "jobID": job_id.map(|id| id.to_string()),
        "status": row.get::<String, _>("status"),
        "startedAt": started_at.to_rfc3339(),
        "finishedAt": finished_at.map(|t| t.to_rfc3339()),
        "hwmAfter": hwm_after.map(|t| t.to_rfc3339()),
        "errorQuarantineCount": row.get::<i32, _>("error_quarantine_count"),
        "skipReason": row.get::<Option<String>, _>("skip_reason"),
        "detail": row.get::<Value, _>("detail"),
    })
}

impl Db {
    /// Cursor page of sync runs (newest first). Cursor is `startedAt|id`.
    pub async fn list_sync_runs(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
    ) -> Result<(Vec<Value>, Option<String>)> {
        let (cursor_started, cursor_id) = parse_sync_run_cursor(cursor)?;
        let limit = limit.clamp(1, 200);
        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            r#"
            select id, organization_id, job_id, status, started_at, finished_at,
                   hwm_after, error_quarantine_count, skip_reason, detail
              from sync_runs
             where organization_id = $1
               and ($2::timestamptz is null or (started_at, id) < ($2, $3))
             order by started_at desc, id desc
             limit $4
            "#,
        )
        .bind(organization_id)
        .bind(cursor_started)
        .bind(cursor_id)
        .bind(limit + 1)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let mut next_cursor = None;
        let mut runs = Vec::new();
        for (idx, row) in rows.into_iter().enumerate() {
            let started_at: DateTime<Utc> = row.get("started_at");
            let id: Uuid = row.get("id");
            if idx as i64 >= limit {
                next_cursor = Some(format!("{}|{id}", started_at.to_rfc3339()));
                break;
            }
            runs.push(sync_run_json(&row));
        }
        Ok((runs, next_cursor))
    }

    pub async fn get_sync_run(&self, organization_id: Uuid, sync_run_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            r#"
            select id, organization_id, job_id, status, started_at, finished_at,
                   hwm_after, error_quarantine_count, skip_reason, detail
              from sync_runs
             where organization_id = $1 and id = $2
            "#,
        )
        .bind(organization_id)
        .bind(sync_run_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        Ok(sync_run_json(&row))
    }

    /// Enqueue `ksef.sync` and a queued sync_run. Idempotent via Idempotency-Key.
    pub async fn enqueue_sync_run(
        &self,
        organization_id: Uuid,
        idempotency_key: &str,
        actor_user_id: Option<Uuid>,
    ) -> Result<(u16, Value)> {
        let mut tx = self.org_tx(organization_id).await?;

        if let Some(row) = sqlx::query(
            "select result_status, result_body from sync_run_commands
             where organization_id = $1 and idempotency_key = $2",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .fetch_optional(&mut *tx)
        .await?
        {
            let status: i32 = row.get("result_status");
            return Ok((status as u16, row.get("result_body")));
        }

        let run_id: Uuid = sqlx::query_scalar(
            "insert into sync_runs (organization_id, status)
             values ($1, 'queued')
             returning id",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?;

        let payload = json!({
            "organizationId": organization_id.to_string(),
            "syncRunId": run_id.to_string(),
        });
        let job_id: Uuid = sqlx::query_scalar(
            r#"
            insert into jobs (organization_id, kind, payload, state, idempotency_key, run_after)
            values ($1, $2, $3, 'pending', $4, now())
            on conflict (organization_id, kind, idempotency_key) do update
                set payload = excluded.payload
            returning id
            "#,
        )
        .bind(organization_id)
        .bind(JOB_KSEF_SYNC)
        .bind(&payload)
        .bind(idempotency_key)
        .fetch_one(&mut *tx)
        .await?;

        sqlx::query("update sync_runs set job_id = $1 where id = $2 and organization_id = $3")
            .bind(job_id)
            .bind(run_id)
            .bind(organization_id)
            .execute(&mut *tx)
            .await?;

        let row = sqlx::query(
            r#"
            select id, organization_id, job_id, status, started_at, finished_at,
                   hwm_after, error_quarantine_count, skip_reason, detail
              from sync_runs
             where organization_id = $1 and id = $2
            "#,
        )
        .bind(organization_id)
        .bind(run_id)
        .fetch_one(&mut *tx)
        .await?;
        let body = sync_run_json(&row);

        sqlx::query(
            "insert into sync_run_commands
                (organization_id, idempotency_key, sync_run_id, result_status, result_body)
             values ($1, $2, $3, 202, $4)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(run_id)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            audit::action::SYNC_ENQUEUE,
            "syncRun",
            &run_id.to_string(),
            json!({ "jobId": job_id.to_string() }),
        )
        .await?;

        tx.commit().await?;
        Ok((202, body))
    }

    pub async fn mark_sync_run_running(
        &self,
        organization_id: Uuid,
        sync_run_id: Uuid,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        let updated = sqlx::query(
            r#"
            update sync_runs
               set status = 'running',
                   started_at = coalesce(started_at, now())
             where id = $1
               and organization_id = $2
               and status in ('queued', 'running', 'failed')
            "#,
        )
        .bind(sync_run_id)
        .bind(organization_id)
        .execute(&mut *tx)
        .await?
        .rows_affected();
        tx.commit().await?;
        if updated == 0 {
            return Err(PersistenceError::NotFound);
        }
        Ok(())
    }

    pub async fn finish_sync_run_skipped(
        &self,
        organization_id: Uuid,
        sync_run_id: Uuid,
        reason: &str,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        let hwm = current_org_hwm(&mut tx, organization_id).await?;
        sqlx::query(
            r#"
            update sync_runs
               set status = 'skipped',
                   finished_at = now(),
                   skip_reason = $3,
                   hwm_after = $4,
                   error_quarantine_count = 0,
                   detail = jsonb_build_object('mode', 'dry_run')
             where id = $1
               and organization_id = $2
            "#,
        )
        .bind(sync_run_id)
        .bind(organization_id)
        .bind(reason)
        .bind(hwm)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    pub async fn finish_sync_run_completed(
        &self,
        organization_id: Uuid,
        sync_run_id: Uuid,
        hwm_after: Option<DateTime<Utc>>,
        error_quarantine_count: i32,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        sqlx::query(
            r#"
            update sync_runs
               set status = 'completed',
                   finished_at = now(),
                   skip_reason = null,
                   hwm_after = $3,
                   error_quarantine_count = $4,
                   detail = jsonb_build_object('mode', 'live')
             where id = $1
               and organization_id = $2
            "#,
        )
        .bind(sync_run_id)
        .bind(organization_id)
        .bind(hwm_after)
        .bind(error_quarantine_count)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    pub async fn finish_sync_run_failed(
        &self,
        organization_id: Uuid,
        sync_run_id: Uuid,
        error_safe: &str,
        error_quarantine_count: i32,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        let hwm = current_org_hwm(&mut tx, organization_id).await?;
        sqlx::query(
            r#"
            update sync_runs
               set status = 'failed',
                   finished_at = now(),
                   hwm_after = $3,
                   error_quarantine_count = $4,
                   detail = jsonb_build_object('error', $5::text, 'mode', 'live')
             where id = $1
               and organization_id = $2
            "#,
        )
        .bind(sync_run_id)
        .bind(organization_id)
        .bind(hwm)
        .bind(error_quarantine_count)
        .bind(error_safe)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    /// Worker entry: mark running, dry-run skip without credentials, or Gate A complete.
    ///
    /// Returns terminal sync-run status: `skipped` / `completed` / `failed`.
    pub async fn handle_ksef_sync(&self, payload: &Value) -> Result<&'static str> {
        let organization_id = parse_uuid_field(payload, "organizationId")?;
        let sync_run_id = parse_uuid_field(payload, "syncRunId")?;
        self.mark_sync_run_running(organization_id, sync_run_id)
            .await?;
        match try_execute_live_ksef_sync(self, organization_id).await? {
            LiveSyncOutcome::Skipped { reason } => {
                self.finish_sync_run_skipped(organization_id, sync_run_id, reason)
                    .await?;
                Ok("skipped")
            }
            LiveSyncOutcome::Completed {
                hwm_after,
                error_quarantine_count,
            } => {
                self.finish_sync_run_completed(
                    organization_id,
                    sync_run_id,
                    hwm_after,
                    error_quarantine_count,
                )
                .await?;
                Ok("completed")
            }
            LiveSyncOutcome::Failed {
                error_safe,
                error_quarantine_count,
            } => {
                self.finish_sync_run_failed(
                    organization_id,
                    sync_run_id,
                    &error_safe,
                    error_quarantine_count,
                )
                .await?;
                Err(PersistenceError::InvalidRequest(format!(
                    "live sync failed: {error_safe}"
                )))
            }
        }
    }
}

async fn current_org_hwm(
    tx: &mut Transaction<'_, Postgres>,
    organization_id: Uuid,
) -> Result<Option<DateTime<Utc>>> {
    let hwm: Option<DateTime<Utc>> = sqlx::query_scalar(
        "select max(permanent_storage_hwm) from ksef_sync_checkpoints
         where organization_id = $1",
    )
    .bind(organization_id)
    .fetch_one(&mut **tx)
    .await?;
    Ok(hwm)
}

fn parse_sync_run_cursor(cursor: Option<&str>) -> Result<(Option<DateTime<Utc>>, Option<Uuid>)> {
    match cursor {
        None => Ok((None, None)),
        Some(raw) => {
            let (ts, id) = raw
                .split_once('|')
                .ok_or_else(|| PersistenceError::InvalidRequest("invalid cursor".into()))?;
            let started = DateTime::parse_from_rfc3339(ts)
                .map(|dt| dt.with_timezone(&Utc))
                .map_err(|_| PersistenceError::InvalidRequest("invalid cursor".into()))?;
            let id = Uuid::parse_str(id)
                .map_err(|_| PersistenceError::InvalidRequest("invalid cursor".into()))?;
            Ok((Some(started), Some(id)))
        }
    }
}

fn parse_uuid_field(payload: &Value, field: &str) -> Result<Uuid> {
    let raw = payload
        .get(field)
        .and_then(|v| v.as_str())
        .ok_or_else(|| PersistenceError::InvalidRequest(format!("{field} required")))?;
    Uuid::parse_str(raw).map_err(|_| PersistenceError::InvalidRequest(format!("invalid {field}")))
}
