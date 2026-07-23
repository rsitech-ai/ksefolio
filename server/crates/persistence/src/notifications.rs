//! Notification events + outbox fan-out. Push payloads stay opaque (event ID only).

use serde_json::{json, Value};
use sqlx::{Postgres, Row, Transaction};
use uuid::Uuid;

use crate::{Db, PersistenceError, Result};

pub const OUTBOX_TOPIC_NOTIFICATION_DISPATCH: &str = "notification.dispatch";
pub const NOTIFICATION_OUTBOX_MAX_ATTEMPTS: i32 = 5;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NotificationDeliveryStatus {
    Sent,
    Retryable,
    Permanent,
}

impl NotificationDeliveryStatus {
    fn as_str(self) -> &'static str {
        match self {
            Self::Sent => "sent",
            Self::Retryable => "retryable",
            Self::Permanent => "permanent",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ClaimedNotificationOutbox {
    pub outbox_id: Uuid,
    pub organization_id: Uuid,
    pub event_id: Uuid,
    pub attempt: i32,
}

/// Create a notification event and enqueue an opaque outbox dispatch in one TX.
pub async fn enqueue_in_tx(
    tx: &mut Transaction<'_, Postgres>,
    organization_id: Uuid,
    category: &str,
    route_token: &str,
    detail: Value,
) -> Result<Uuid> {
    let event_id: Uuid = sqlx::query_scalar(
        "insert into notification_events
            (organization_id, category, route_token, detail)
         values ($1, $2, $3, $4)
         returning id",
    )
    .bind(organization_id)
    .bind(category)
    .bind(route_token)
    .bind(detail)
    .fetch_one(&mut **tx)
    .await?;

    // Outbox payload: opaque event ID only — never financial fields.
    let payload = json!({ "eventID": event_id.to_string() });
    sqlx::query(
        "insert into outbox_events (organization_id, topic, payload)
         values ($1, $2, $3)",
    )
    .bind(organization_id)
    .bind(OUTBOX_TOPIC_NOTIFICATION_DISPATCH)
    .bind(payload)
    .execute(&mut **tx)
    .await?;

    Ok(event_id)
}

impl Db {
    /// Authorized notification detail after a push/deep-link open.
    pub async fn notification_event(&self, organization_id: Uuid, event_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select id, category, route_token, created_at, detail
               from notification_events
              where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(event_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;

        let created_at: chrono::DateTime<chrono::Utc> = row.get("created_at");
        Ok(json!({
            "id": row.get::<Uuid, _>("id").to_string(),
            "category": row.get::<String, _>("category"),
            "routeToken": row.get::<String, _>("route_token"),
            "createdAt": created_at.to_rfc3339(),
            "detail": row.get::<Value, _>("detail"),
        }))
    }

    /// Claim unpublished notification.dispatch outbox rows for the worker.
    pub async fn claim_notification_outbox(
        &self,
        worker_id: &str,
        lease_seconds: i64,
        limit: i64,
    ) -> Result<Vec<ClaimedNotificationOutbox>> {
        let mut tx = self.worker_tx().await?;
        sqlx::query(
            r#"
            update outbox_events
               set dead_lettered_at = now(),
                   last_delivery_error = coalesce(
                       last_delivery_error,
                       'notification delivery attempts exhausted'
                   ),
                   claim_owner = null,
                   claim_expires_at = null
             where published_at is null
               and dead_lettered_at is null
               and topic = $1
               and delivery_attempt >= $2
               and (
                   claim_owner is null
                   or claim_expires_at <= now()
               )
            "#,
        )
        .bind(OUTBOX_TOPIC_NOTIFICATION_DISPATCH)
        .bind(NOTIFICATION_OUTBOX_MAX_ATTEMPTS)
        .execute(&mut *tx)
        .await?;
        let rows = sqlx::query(
            r#"
            with claimable as (
                select id
                  from outbox_events
                 where published_at is null
                   and dead_lettered_at is null
                   and topic = $1
                   and organization_id is not null
                   and delivery_attempt < $5
                   and (
                       claim_owner is null
                       or claim_expires_at <= now()
                   )
                 order by created_at
                 for update skip locked
                 limit $4
            )
            update outbox_events outbox
               set claim_owner = $2,
                   claim_expires_at = now() + make_interval(secs => $3),
                   delivery_attempt = delivery_attempt + 1
              from claimable
             where outbox.id = claimable.id
            returning outbox.id, outbox.organization_id, outbox.payload,
                      outbox.delivery_attempt
            "#,
        )
        .bind(OUTBOX_TOPIC_NOTIFICATION_DISPATCH)
        .bind(worker_id)
        .bind(lease_seconds.max(1) as f64)
        .bind(limit.clamp(1, 100))
        .bind(NOTIFICATION_OUTBOX_MAX_ATTEMPTS)
        .fetch_all(&mut *tx)
        .await?;

        let mut claimed = Vec::new();
        for row in rows {
            let outbox_id: Uuid = row.get("id");
            let organization_id: Uuid = row.get("organization_id");
            let payload: Value = row.get("payload");
            let attempt: i32 = row.get("delivery_attempt");
            let event_id = payload
                .get("eventID")
                .and_then(|v| v.as_str())
                .and_then(|s| Uuid::parse_str(s).ok());
            let Some(event_id) = event_id else {
                let terminal = sqlx::query(
                    r#"
                    update outbox_events
                       set dead_lettered_at = now(),
                           last_delivery_error =
                               'notification outbox missing valid eventID',
                           claim_owner = null,
                           claim_expires_at = null
                     where id = $1
                       and published_at is null
                       and dead_lettered_at is null
                       and claim_owner = $2
                       and delivery_attempt = $3
                    "#,
                )
                .bind(outbox_id)
                .bind(worker_id)
                .bind(attempt)
                .execute(&mut *tx)
                .await?;
                if terminal.rows_affected() != 1 {
                    return Err(PersistenceError::Conflict);
                }
                continue;
            };
            claimed.push(ClaimedNotificationOutbox {
                outbox_id,
                organization_id,
                event_id,
                attempt,
            });
        }
        tx.commit().await?;
        Ok(claimed)
    }

    pub async fn renew_notification_outbox_claim(
        &self,
        outbox_id: Uuid,
        worker_id: &str,
        attempt: i32,
        lease_seconds: i64,
    ) -> Result<bool> {
        let mut tx = self.worker_tx().await?;
        let renewed = sqlx::query(
            r#"
            update outbox_events
               set claim_expires_at = now() + make_interval(secs => $4)
             where id = $1
               and published_at is null
               and dead_lettered_at is null
               and claim_owner = $2
               and delivery_attempt = $3
               and claim_expires_at > now()
            "#,
        )
        .bind(outbox_id)
        .bind(worker_id)
        .bind(attempt)
        .bind(lease_seconds.max(1) as f64)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(renewed.rows_affected() == 1)
    }

    pub async fn mark_outbox_published(
        &self,
        outbox_id: Uuid,
        worker_id: &str,
        attempt: i32,
    ) -> Result<()> {
        let mut tx = self.worker_tx().await?;
        let published = sqlx::query(
            r#"
            update outbox_events
               set published_at = now(),
                   claim_owner = null,
                   claim_expires_at = null
             where id = $1
               and published_at is null
               and dead_lettered_at is null
               and claim_owner = $2
               and delivery_attempt = $3
               and claim_expires_at > now()
            "#,
        )
        .bind(outbox_id)
        .bind(worker_id)
        .bind(attempt)
        .execute(&mut *tx)
        .await?;
        if published.rows_affected() != 1 {
            return Err(PersistenceError::Conflict);
        }
        tx.commit().await?;
        Ok(())
    }

    /// Devices still eligible for one event/provider fan-out.
    ///
    /// Sent and permanent target receipts are terminal and are therefore
    /// excluded from every later outbox attempt.
    pub async fn org_push_devices_for_delivery(
        &self,
        organization_id: Uuid,
        event_id: Uuid,
        provider: &str,
    ) -> Result<Vec<(Uuid, String)>> {
        let rows = sqlx::query(
            r#"
            select d.id, d.push_token
              from device_sessions d
              join organization_members m on m.user_id = d.user_id
             where m.organization_id = $1
               and d.revoked_at is null
               and d.push_token is not null
               and length(d.push_token) > 0
               and not exists (
                   select 1
                     from notification_deliveries delivery
                    where delivery.organization_id = $1
                      and delivery.notification_event_id = $2
                      and delivery.device_session_id = d.id
                      and delivery.provider = $3
                      and delivery.status in ('sent', 'permanent')
               )
             order by d.id
            "#,
        )
        .bind(organization_id)
        .bind(event_id)
        .bind(provider)
        .fetch_all(self.pool())
        .await?;
        Ok(rows
            .into_iter()
            .map(|r| (r.get("id"), r.get("push_token")))
            .collect())
    }

    pub async fn record_notification_delivery(
        &self,
        organization_id: Uuid,
        event_id: Uuid,
        device_session_id: Uuid,
        provider: &str,
        status: NotificationDeliveryStatus,
        last_error: Option<&str>,
    ) -> Result<()> {
        let mut tx = self.org_tx(organization_id).await?;
        let idempotency_key = format!("{event_id}:{device_session_id}:{provider}");
        sqlx::query(
            r#"
            insert into notification_deliveries
                (notification_event_id, organization_id, device_session_id,
                 provider, status, sent_at, last_error, idempotency_key,
                 terminal_at)
            values ($1, $2, $3, $4, $5,
                    case when $5 = 'sent' then now() else null end,
                    $6, $7,
                    case when $5 in ('sent', 'permanent') then now() else null end)
            on conflict
                (notification_event_id, device_session_id, provider)
                where idempotency_key is not null
            do update set
                status = case
                    when notification_deliveries.status in ('sent', 'permanent')
                        then notification_deliveries.status
                    else excluded.status
                end,
                attempt_count = notification_deliveries.attempt_count + 1,
                updated_at = now(),
                sent_at = case
                    when notification_deliveries.status = 'sent'
                        then notification_deliveries.sent_at
                    when excluded.status = 'sent'
                        then now()
                    else null
                end,
                terminal_at = case
                    when notification_deliveries.status in ('sent', 'permanent')
                        then coalesce(notification_deliveries.terminal_at, now())
                    when excluded.status in ('sent', 'permanent')
                        then now()
                    else null
                end,
                last_error = case
                    when notification_deliveries.status in ('sent', 'permanent')
                        then notification_deliveries.last_error
                    else excluded.last_error
                end
            "#,
        )
        .bind(event_id)
        .bind(organization_id)
        .bind(device_session_id)
        .bind(provider)
        .bind(status.as_str())
        .bind(last_error)
        .bind(idempotency_key)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(())
    }

    pub async fn dead_letter_notification_outbox(
        &self,
        outbox_id: Uuid,
        worker_id: &str,
        attempt: i32,
        last_error: &str,
    ) -> Result<()> {
        let mut tx = self.worker_tx().await?;
        let terminal = sqlx::query(
            r#"
            update outbox_events
               set dead_lettered_at = now(),
                   last_delivery_error = $4,
                   claim_owner = null,
                   claim_expires_at = null
             where id = $1
               and published_at is null
               and dead_lettered_at is null
               and claim_owner = $2
               and delivery_attempt = $3
               and claim_expires_at > now()
            "#,
        )
        .bind(outbox_id)
        .bind(worker_id)
        .bind(attempt)
        .bind(last_error)
        .execute(&mut *tx)
        .await?;
        if terminal.rows_affected() != 1 {
            return Err(PersistenceError::Conflict);
        }
        tx.commit().await?;
        Ok(())
    }

    /// Opaque envelope fields for a notification event (no detail leakage).
    pub async fn notification_envelope(
        &self,
        organization_id: Uuid,
        event_id: Uuid,
    ) -> Result<(String, String)> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select category, route_token from notification_events
              where organization_id = $1 and id = $2",
        )
        .bind(organization_id)
        .bind(event_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        tx.commit().await?;
        Ok((row.get("category"), row.get("route_token")))
    }
}
