//! Organization data export + user deletion-request workflows (§21.2).
//!
//! Ceiling: deletion clears sessions/tokens and records an operator queue row.
//! It does **not** erase organization invoices, settlements, or audit history
//! (legal hold / statutory retention). Full org erasure remains an operator
//! maintenance path, not self-serve.

use chrono::{DateTime, Duration, Utc};
use ksefolio_job_runner::JOB_ORG_EXPORT;
use serde_json::{json, Value};
use sqlx::Row;
use std::io::{Cursor, Write};
use uuid::Uuid;
use zip::write::SimpleFileOptions;
use zip::CompressionMethod;
use zip::ZipWriter;

use crate::audit;
use crate::tokens::{self, EXPORT_DOWNLOAD_PREFIX};
use crate::{Db, PersistenceError, Result};

/// Honest legal-hold note returned on every deletion request.
pub const LEGAL_HOLD_NOTE: &str = "Organization financial records (invoices, settlements, \
audit trail, and raw KSeF archives) are retained under legal-hold / statutory retention. \
This request clears your device sessions and tokens and queues operator review; it does \
not erase organization books.";

const EXPORT_TTL_DAYS: i64 = 7;
const MAX_ACTIVE_EXPORT_DOWNLOAD_GRANTS: i64 = 8;

fn export_json(row: &sqlx::postgres::PgRow) -> Value {
    let created_at: DateTime<Utc> = row.get("created_at");
    let finished_at: Option<DateTime<Utc>> = row.get("finished_at");
    let expires_at: Option<DateTime<Utc>> = row.get("expires_at");
    let job_id: Option<Uuid> = row.get("job_id");
    let status: String = row.get("status");
    let body = json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "organizationID": row.get::<Uuid, _>("organization_id").to_string(),
        "requestedByUserID": row.get::<Uuid, _>("requested_by_user_id").to_string(),
        "jobID": job_id.map(|id| id.to_string()),
        "status": status,
        "format": row.get::<String, _>("format"),
        "includeRaw": row.get::<bool, _>("include_raw"),
        "invoiceCount": row.get::<i32, _>("invoice_count"),
        "settlementCount": row.get::<i32, _>("settlement_count"),
        "createdAt": created_at.to_rfc3339(),
        "finishedAt": finished_at.map(|t| t.to_rfc3339()),
        "expiresAt": expires_at.map(|t| t.to_rfc3339()),
        "errorSafe": row.get::<Option<String>, _>("error_safe"),
        "byteLength": row.get::<Option<i64>, _>("byte_length"),
        "contentType": row.get::<Option<String>, _>("content_type"),
        "sha256": row.get::<Option<String>, _>("sha256"),
    });
    body
}

const EXPORT_SELECT: &str = r#"
    select id, organization_id, requested_by_user_id, job_id, status, format, include_raw,
           invoice_count, settlement_count, created_at, finished_at, expires_at,
           error_safe, byte_length, content_type, sha256, object_key
      from data_exports
"#;

impl Db {
    /// Enqueue an org export job. Idempotent via Idempotency-Key.
    pub async fn enqueue_org_export(
        &self,
        organization_id: Uuid,
        user_id: Uuid,
        idempotency_key: &str,
        format: &str,
        include_raw: bool,
    ) -> Result<(u16, Value)> {
        if format != "json" && format != "zip" {
            return Err(PersistenceError::InvalidRequest(
                "format must be json or zip".into(),
            ));
        }
        let mut tx = self.org_tx(organization_id).await?;

        if let Some(row) = sqlx::query(
            "select result_status, result_body from data_export_commands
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

        let export_id: Uuid = sqlx::query_scalar(
            "insert into data_exports
                (organization_id, requested_by_user_id, status, format, include_raw)
             values ($1, $2, 'queued', $3, $4)
             returning id",
        )
        .bind(organization_id)
        .bind(user_id)
        .bind(format)
        .bind(include_raw)
        .fetch_one(&mut *tx)
        .await?;

        let payload = json!({
            "organizationId": organization_id.to_string(),
            "exportId": export_id.to_string(),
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
        .bind(JOB_ORG_EXPORT)
        .bind(&payload)
        .bind(idempotency_key)
        .fetch_one(&mut *tx)
        .await?;

        sqlx::query("update data_exports set job_id = $1 where id = $2 and organization_id = $3")
            .bind(job_id)
            .bind(export_id)
            .bind(organization_id)
            .execute(&mut *tx)
            .await?;

        let row = sqlx::query(&format!(
            "{EXPORT_SELECT} where organization_id = $1 and id = $2"
        ))
        .bind(organization_id)
        .bind(export_id)
        .fetch_one(&mut *tx)
        .await?;

        let body = export_json(&row);
        sqlx::query(
            "insert into data_export_commands
                (organization_id, idempotency_key, export_id, result_status, result_body)
             values ($1, $2, $3, $4, $5)",
        )
        .bind(organization_id)
        .bind(idempotency_key)
        .bind(export_id)
        .bind(202_i32)
        .bind(&body)
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            Some(user_id),
            "organization.export.request",
            "dataExport",
            &export_id.to_string(),
            json!({
                "format": format,
                "includeRaw": include_raw,
            }),
        )
        .await?;

        tx.commit().await?;
        Ok((202, body))
    }

    pub async fn get_org_export(&self, organization_id: Uuid, export_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(&format!(
            "{EXPORT_SELECT} where organization_id = $1 and id = $2"
        ))
        .bind(organization_id)
        .bind(export_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        Ok(export_json(&row))
    }

    /// Latest export requested by this user in the active organization.
    pub async fn latest_user_org_export(
        &self,
        organization_id: Uuid,
        user_id: Uuid,
    ) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(&format!(
            "{EXPORT_SELECT}
             where organization_id = $1 and requested_by_user_id = $2
             order by created_at desc, id desc
             limit 1"
        ))
        .bind(organization_id)
        .bind(user_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        Ok(export_json(&row))
    }

    /// Load export artifact by opaque download token (hashed). Caller must
    /// authorize that the requester owns the export.
    pub async fn load_export_download(
        &self,
        download_token: &str,
        user_id: Uuid,
    ) -> Result<(String, String, Vec<u8>)> {
        let hash = tokens::hash(download_token);
        // Worker role: download token is global opaque; bind the hashed grant
        // to its requester before loading export metadata.
        let mut tx = self.worker_tx().await?;
        let row = sqlx::query(
            r#"
            select e.organization_id, e.requested_by_user_id, e.status, e.object_key,
                   e.content_type, e.expires_at
              from data_export_download_grants g
              join data_exports e on e.id = g.export_id
             where g.token_hash = $1
               and g.requested_by_user_id = $2
               and g.expires_at > now()
            "#,
        )
        .bind(&hash)
        .bind(user_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;

        let status: String = row.get("status");
        if status != "completed" {
            return Err(PersistenceError::NotFound);
        }
        let expires_at: Option<DateTime<Utc>> = row.get("expires_at");
        if expires_at.is_some_and(|t| t < Utc::now()) {
            return Err(PersistenceError::NotFound);
        }
        let object_key: String = row
            .get::<Option<String>, _>("object_key")
            .ok_or(PersistenceError::NotFound)?;
        let content_type: String = row
            .get::<Option<String>, _>("content_type")
            .unwrap_or_else(|| "application/octet-stream".into());
        let bytes = self
            .object_store()?
            .get_bytes(&object_key)
            .await
            .map_err(|e| PersistenceError::InvalidRequest(format!("object store: {e}")))?;
        let filename = if content_type.contains("zip") {
            "ksefolio-export.zip".into()
        } else {
            "ksefolio-export.json".into()
        };
        Ok((content_type, filename, bytes))
    }

    /// Record a deletion request, clear all sessions/tokens for the user.
    /// Does not destroy organization financial records.
    pub async fn create_deletion_request(&self, user_id: Uuid) -> Result<Value> {
        let mut tx = self.pool().begin().await?;

        let request_id: Uuid = sqlx::query_scalar(
            "insert into deletion_requests
                (user_id, status, legal_hold_note, operator_process, sessions_cleared_at)
             values ($1, 'operator_review', $2, 'self_host_operator_review', now())
             returning id",
        )
        .bind(user_id)
        .bind(LEGAL_HOLD_NOTE)
        .fetch_one(&mut *tx)
        .await?;

        // Clear all device sessions + refresh + access tokens for this user.
        let sessions: Vec<Uuid> = sqlx::query_scalar(
            "select id from device_sessions where user_id = $1 and revoked_at is null",
        )
        .bind(user_id)
        .fetch_all(&mut *tx)
        .await?;

        sqlx::query(
            "update device_sessions set revoked_at = now()
             where user_id = $1 and revoked_at is null",
        )
        .bind(user_id)
        .execute(&mut *tx)
        .await?;

        for session_id in &sessions {
            sqlx::query(
                "update refresh_tokens set revoked_at = now()
                 where device_session_id = $1 and revoked_at is null",
            )
            .bind(session_id)
            .execute(&mut *tx)
            .await?;
            sqlx::query("delete from access_tokens where device_session_id = $1")
                .bind(session_id)
                .execute(&mut *tx)
                .await?;
        }

        let created_at: DateTime<Utc> =
            sqlx::query_scalar("select created_at from deletion_requests where id = $1")
                .bind(request_id)
                .fetch_one(&mut *tx)
                .await?;

        tx.commit().await?;

        // Best-effort audit on each membership org (opaque resource id only).
        if let Ok(memberships) = self.memberships(user_id).await {
            for membership in memberships {
                let mut org_tx = self.org_tx(membership.organization_id).await?;
                let _ = audit::append_in_tx(
                    &mut org_tx,
                    membership.organization_id,
                    Some(user_id),
                    "user.deletion_request",
                    "deletionRequest",
                    &request_id.to_string(),
                    json!({
                        "sessionsCleared": sessions.len(),
                        "legalHold": true,
                    }),
                )
                .await;
                let _ = org_tx.commit().await;
            }
        }

        Ok(json!({
            "id": request_id.to_string(),
            "status": "operator_review",
            "legalHoldNote": LEGAL_HOLD_NOTE,
            "operatorProcess": "self_host_operator_review",
            "sessionsCleared": sessions.len(),
            "createdAt": created_at.to_rfc3339(),
        }))
    }

    /// Worker: materialize invoice summaries + settlements into object storage.
    pub async fn handle_org_export(&self, payload: &Value) -> Result<()> {
        let organization_id = parse_uuid_field(payload, "organizationId")?;
        let export_id = parse_uuid_field(payload, "exportId")?;

        let mut tx = self.org_tx(organization_id).await?;
        let meta = sqlx::query(
            "select format, include_raw, requested_by_user_id, status
               from data_exports
              where organization_id = $1 and id = $2
              for update",
        )
        .bind(organization_id)
        .bind(export_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;

        let status: String = meta.get("status");
        if status == "completed" {
            tx.commit().await?;
            return Ok(());
        }

        sqlx::query(
            "update data_exports set status = 'running' where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(export_id)
        .execute(&mut *tx)
        .await?;

        let format: String = meta.get("format");
        let include_raw: bool = meta.get("include_raw");
        let requested_by: Uuid = meta.get("requested_by_user_id");

        let invoice_rows = sqlx::query(
            "select invoice_summary_json(invoices.*) as summary,
                    invoices.id,
                    r.object_key as raw_object_key,
                    r.content_type as raw_content_type,
                    r.sha256 as raw_sha256
               from invoices
               left join raw_documents r on r.id = invoices.raw_document_id
              where invoices.organization_id = $1
              order by invoices.issue_date desc, invoices.id desc",
        )
        .bind(organization_id)
        .fetch_all(&mut *tx)
        .await?;

        let settlement_rows = sqlx::query(
            r#"
            select id, invoice_id, kind, amount, currency, occurred_at, note, created_at
              from settlement_events
             where organization_id = $1
             order by occurred_at asc, id asc
            "#,
        )
        .bind(organization_id)
        .fetch_all(&mut *tx)
        .await?;
        tx.commit().await?;

        let mut invoices = Vec::with_capacity(invoice_rows.len());
        for row in &invoice_rows {
            let mut summary: Value = row.get("summary");
            if include_raw {
                if let Some(key) = row.get::<Option<String>, _>("raw_object_key") {
                    match self.object_store()?.get_bytes(&key).await {
                        Ok(bytes) => {
                            use base64::Engine;
                            summary["rawXmlBase64"] =
                                json!(base64::engine::general_purpose::STANDARD.encode(&bytes));
                            summary["rawContentType"] =
                                json!(row.get::<Option<String>, _>("raw_content_type"));
                            summary["rawSha256"] =
                                json!(row.get::<Option<String>, _>("raw_sha256"));
                        }
                        Err(_) => {
                            summary["rawXmlError"] = json!("unavailable");
                        }
                    }
                }
            }
            invoices.push(summary);
        }

        let settlements: Vec<Value> = settlement_rows
            .iter()
            .map(|row| {
                let occurred_at: DateTime<Utc> = row.get("occurred_at");
                let created_at: DateTime<Utc> = row.get("created_at");
                let amount: rust_decimal::Decimal = row.get("amount");
                json!({
                    "id": row.get::<Uuid, _>("id").to_string(),
                    "invoiceID": row.get::<Uuid, _>("invoice_id").to_string(),
                    "kind": row.get::<String, _>("kind"),
                    "amount": {
                        "amount": amount.to_string(),
                        "currency": row.get::<String, _>("currency"),
                    },
                    "occurredAt": occurred_at.to_rfc3339(),
                    "note": row.get::<Option<String>, _>("note"),
                    "createdAt": created_at.to_rfc3339(),
                })
            })
            .collect();

        let invoice_count = invoices.len() as i32;
        let settlement_count = settlements.len() as i32;
        let payload_doc = json!({
            "schema": "ksefolio.orgExport.v1",
            "organizationID": organization_id.to_string(),
            "exportedAt": Utc::now().to_rfc3339(),
            "includeRaw": include_raw,
            "invoices": invoices,
            "settlements": settlements,
            "legalHoldNote": "Exported snapshots do not authorize erasure of retained org records.",
        });
        let json_bytes = serde_json::to_vec_pretty(&payload_doc)
            .map_err(|e| PersistenceError::InvalidRequest(e.to_string()))?;

        let (bytes, content_type) = if format == "zip" {
            let zipped = zip_single_file("export.json", &json_bytes)?;
            (zipped, "application/zip".to_string())
        } else {
            (json_bytes, "application/json".to_string())
        };

        let object = self
            .object_store()?
            .put_bytes(&content_type, &bytes)
            .await
            .map_err(|e| PersistenceError::InvalidRequest(format!("object store: {e}")))?;

        let expires_at = Utc::now() + Duration::days(EXPORT_TTL_DAYS);

        let mut tx = self.org_tx(organization_id).await?;
        sqlx::query(
            r#"
            update data_exports set
                status = 'completed',
                object_key = $3,
                content_type = $4,
                byte_length = $5,
                sha256 = $6,
                invoice_count = $7,
                settlement_count = $8,
                finished_at = now(),
                expires_at = $9,
                error_safe = null
             where organization_id = $1 and id = $2
            "#,
        )
        .bind(organization_id)
        .bind(export_id)
        .bind(&object.key)
        .bind(&content_type)
        .bind(object.byte_length as i64)
        .bind(&object.sha256)
        .bind(invoice_count)
        .bind(settlement_count)
        .bind(expires_at)
        .execute(&mut *tx)
        .await?;

        sqlx::query(
            r#"
            update data_export_commands
               set result_body = result_body
                    || jsonb_build_object(
                        'status', 'completed',
                        'invoiceCount', $3::int,
                        'settlementCount', $4::int,
                        'byteLength', $5::bigint,
                        'contentType', $6::text,
                        'sha256', $7::text,
                        'finishedAt', $8::text,
                        'expiresAt', $9::text
                    )
             where organization_id = $1 and export_id = $2
            "#,
        )
        .bind(organization_id)
        .bind(export_id)
        .bind(invoice_count)
        .bind(settlement_count)
        .bind(object.byte_length as i64)
        .bind(&content_type)
        .bind(&object.sha256)
        .bind(Utc::now().to_rfc3339())
        .bind(expires_at.to_rfc3339())
        .execute(&mut *tx)
        .await?;

        audit::append_in_tx(
            &mut tx,
            organization_id,
            Some(requested_by),
            "organization.export.complete",
            "dataExport",
            &export_id.to_string(),
            json!({
                "format": format,
                "includeRaw": include_raw,
                "invoiceCount": invoice_count,
                "settlementCount": settlement_count,
                "byteLength": object.byte_length,
            }),
        )
        .await?;
        tx.commit().await?;
        Ok(())
    }

    /// Return completed metadata and mint a fresh requester-bound download
    /// capability. Only the token hash is persisted.
    pub async fn get_org_export_for_client(
        &self,
        organization_id: Uuid,
        export_id: Uuid,
        requesting_user_id: Uuid,
    ) -> Result<Value> {
        let mut body = self.get_org_export(organization_id, export_id).await?;
        let requesting_user_id_text = requesting_user_id.to_string();
        let may_reveal_download =
            body["requestedByUserID"].as_str() == Some(requesting_user_id_text.as_str());
        let mut tx = self.org_tx(organization_id).await?;
        if let Some(row) = sqlx::query(
            "select result_body from data_export_commands
             where organization_id = $1 and export_id = $2
             order by created_at desc limit 1",
        )
        .bind(organization_id)
        .bind(export_id)
        .fetch_optional(&mut *tx)
        .await?
        {
            let result: Value = row.get("result_body");
            if body["status"] == "completed" {
                for key in [
                    "invoiceCount",
                    "settlementCount",
                    "byteLength",
                    "contentType",
                    "sha256",
                    "finishedAt",
                    "expiresAt",
                ] {
                    if let Some(v) = result.get(key) {
                        body[key] = v.clone();
                    }
                }
            }
        }
        if may_reveal_download && body["status"] == "completed" {
            // Serialize grant rotation per export. Without this row lock,
            // concurrent polls can each prune against an incomplete snapshot
            // and collectively exceed the retention cap.
            let export_expires_at = sqlx::query_scalar::<_, DateTime<Utc>>(
                r#"
                select expires_at
                  from data_exports
                 where organization_id = $1
                   and id = $2
                   and requested_by_user_id = $3
                   and status = 'completed'
                   and expires_at > now()
                   for update
                "#,
            )
            .bind(organization_id)
            .bind(export_id)
            .bind(requesting_user_id)
            .fetch_optional(&mut *tx)
            .await?;
            if let Some(export_expires_at) = export_expires_at {
                let download_token = tokens::generate(EXPORT_DOWNLOAD_PREFIX);
                let download_hash = tokens::hash(&download_token);
                sqlx::query(
                    "delete from data_export_download_grants
                      where organization_id = $1 and expires_at <= now()",
                )
                .bind(organization_id)
                .execute(&mut *tx)
                .await?;
                sqlx::query(
                    r#"
                    insert into data_export_download_grants
                        (token_hash, organization_id, export_id, requested_by_user_id, expires_at)
                    values ($1, $2, $3, $4, $5)
                    "#,
                )
                .bind(download_hash)
                .bind(organization_id)
                .bind(export_id)
                .bind(requesting_user_id)
                .bind(export_expires_at)
                .execute(&mut *tx)
                .await?;
                sqlx::query(
                    r#"
                    delete from data_export_download_grants
                     where token_hash in (
                        select token_hash
                          from data_export_download_grants
                         where organization_id = $1 and export_id = $2
                         order by created_at desc, token_hash desc
                         offset $3
                     )
                    "#,
                )
                .bind(organization_id)
                .bind(export_id)
                .bind(MAX_ACTIVE_EXPORT_DOWNLOAD_GRANTS)
                .execute(&mut *tx)
                .await?;
                body["downloadPath"] = json!(format!("/v1/exports/download/{download_token}"));
            }
        }
        tx.commit().await?;
        Ok(body)
    }

    pub async fn latest_user_org_export_for_client(
        &self,
        organization_id: Uuid,
        user_id: Uuid,
    ) -> Result<Value> {
        let latest = self
            .latest_user_org_export(organization_id, user_id)
            .await?;
        let export_id = latest["id"]
            .as_str()
            .and_then(|s| Uuid::parse_str(s).ok())
            .ok_or(PersistenceError::NotFound)?;
        self.get_org_export_for_client(organization_id, export_id, user_id)
            .await
    }

    pub async fn mark_org_export_failed(
        &self,
        organization_id: Uuid,
        export_id: Uuid,
        error_safe: &str,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        sqlx::query(
            "update data_exports set status = 'failed', error_safe = $3, finished_at = now()
             where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(export_id)
        .bind(error_safe)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }
}

fn zip_single_file(name: &str, contents: &[u8]) -> Result<Vec<u8>> {
    let mut cursor = Cursor::new(Vec::new());
    {
        let mut zip = ZipWriter::new(&mut cursor);
        let options = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
        zip.start_file(name, options)
            .map_err(|e| PersistenceError::InvalidRequest(format!("zip: {e}")))?;
        zip.write_all(contents)
            .map_err(|e| PersistenceError::InvalidRequest(format!("zip write: {e}")))?;
        zip.finish()
            .map_err(|e| PersistenceError::InvalidRequest(format!("zip finish: {e}")))?;
    }
    Ok(cursor.into_inner())
}

fn parse_uuid_field(payload: &Value, field: &str) -> Result<Uuid> {
    let raw = payload
        .get(field)
        .and_then(|v| v.as_str())
        .ok_or_else(|| PersistenceError::InvalidRequest(format!("{field} required")))?;
    Uuid::parse_str(raw).map_err(|_| PersistenceError::InvalidRequest(format!("invalid {field}")))
}
