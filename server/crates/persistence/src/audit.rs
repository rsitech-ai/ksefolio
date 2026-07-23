//! Append-only audit events. List payloads are opaque-safe (IDs / actions only).

use serde_json::{json, Value};
use sqlx::{Postgres, Row, Transaction};
use uuid::Uuid;

use crate::{Db, PersistenceError, Result};

/// Stable action strings for production-critical mutations.
pub mod action {
    pub const SETTLEMENT_CONFIRM: &str = "settlement.confirm";
    pub const SETTLEMENT_REJECT: &str = "settlement.reject";
    pub const SETTLEMENT_MANUAL: &str = "settlement.manual";
    pub const SETTLEMENT_ALLOCATE: &str = "settlement.allocate";
    pub const SETTLEMENT_REVERSE: &str = "settlement.reverse";
    pub const IMPORT_CREATE: &str = "bank_import.create";
    pub const IMPORT_REVERSE: &str = "bank_import.reverse";
    pub const BANK_TRANSACTION_CLASSIFY: &str = "bank_transaction.classify";
    pub const DEVICE_REVOKE: &str = "device.revoke";
    pub const POLICY_UPDATE: &str = "policy.update";
    pub const JOB_REQUEUE: &str = "job.requeue";
    pub const SYNC_ENQUEUE: &str = "sync.enqueue";
    pub const INVOICE_EXPORT_RAW: &str = "invoice.export_raw";
    pub const MEMBER_ROLE_CHANGE: &str = "organization.member.role_change";
}

/// Insert one audit row inside an open org-scoped transaction.
/// Returns the monotonic sequence used as the list cursor.
pub async fn append_in_tx(
    tx: &mut Transaction<'_, Postgres>,
    organization_id: Uuid,
    actor_user_id: Option<Uuid>,
    action: &str,
    resource_type: &str,
    resource_id: &str,
    detail: Value,
) -> Result<i64> {
    let sequence: i64 = sqlx::query_scalar(
        "insert into audit_events
            (organization_id, actor_user_id, action, resource_type, resource_id, detail)
         values ($1, $2, $3, $4, $5, $6)
         returning sequence",
    )
    .bind(organization_id)
    .bind(actor_user_id)
    .bind(action)
    .bind(resource_type)
    .bind(resource_id)
    .bind(detail)
    .fetch_one(&mut **tx)
    .await?;
    Ok(sequence)
}

impl Db {
    /// Standalone append (own org TX). Used by route-level audit hooks.
    pub async fn append_audit_event(
        &self,
        organization_id: Uuid,
        actor_user_id: Option<Uuid>,
        action: &str,
        resource_type: &str,
        resource_id: &str,
        detail: Value,
    ) -> Result<i64> {
        let mut tx = self.org_tx(organization_id).await?;
        let sequence = append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            action,
            resource_type,
            resource_id,
            detail,
        )
        .await?;
        tx.commit().await?;
        Ok(sequence)
    }

    /// Cursor-paginated audit events for one organization (RLS + explicit predicate).
    /// Cursor is the last `sequence` string from the previous page.
    pub async fn list_audit_events(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
    ) -> Result<(Vec<Value>, Option<String>)> {
        let after: i64 = cursor
            .map(|c| c.parse())
            .transpose()
            .map_err(|_| PersistenceError::InvalidRequest("invalid cursor".into()))?
            .unwrap_or(0);
        let limit = limit.clamp(1, 200);
        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            r#"
            select sequence, occurred_at, actor_user_id, action,
                   resource_type, resource_id, detail
              from audit_events
             where organization_id = $1
               and sequence > $2
             order by sequence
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
        let mut events = Vec::new();
        for (idx, row) in rows.into_iter().enumerate() {
            let sequence: i64 = row.get("sequence");
            if idx as i64 >= limit {
                next_cursor = Some(sequence.to_string());
                break;
            }
            let occurred_at: chrono::DateTime<chrono::Utc> = row.get("occurred_at");
            let actor: Option<Uuid> = row.get("actor_user_id");
            events.push(json!({
                "sequence": sequence.to_string(),
                "occurredAt": occurred_at.to_rfc3339(),
                "actorUserID": actor.map(|u| u.to_string()),
                "action": row.get::<String, _>("action"),
                "resourceType": row.get::<String, _>("resource_type"),
                "resourceID": row.get::<String, _>("resource_id"),
                "detail": row.get::<Value, _>("detail"),
            }));
        }
        Ok((events, next_cursor))
    }
}
