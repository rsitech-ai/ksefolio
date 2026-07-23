//! Client policy reads and authorized updates.

use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::audit;
use crate::{Db, PersistenceError, Result};

impl Db {
    pub async fn client_policy(&self, organization_id: Uuid) -> Result<Value> {
        let mut tx = self.org_tx(organization_id).await?;
        let row = sqlx::query(
            "select ai_policy, spotlight_indexing_allowed, cache_retention_days,
                    notification_preview_allowed, require_local_auth_for_sensitive_actions
             from client_policies where organization_id = $1",
        )
        .bind(organization_id)
        .fetch_optional(&mut *tx)
        .await?;
        tx.commit().await?;

        Ok(match row {
            Some(row) => policy_json(&row),
            None => default_policy_json(),
        })
    }

    /// Upsert client policy. Caller must enforce `client_policy.manage`.
    #[allow(clippy::too_many_arguments)]
    pub async fn update_client_policy(
        &self,
        organization_id: Uuid,
        actor_user_id: Option<Uuid>,
        ai_policy: Option<&str>,
        spotlight_indexing_allowed: Option<bool>,
        cache_retention_days: Option<i32>,
        notification_preview_allowed: Option<bool>,
        require_local_auth_for_sensitive_actions: Option<bool>,
    ) -> Result<Value> {
        if let Some(policy) = ai_policy {
            match policy {
                "aiDisabled"
                | "onDeviceOnly"
                | "onDeviceWithDownloadableModels"
                | "managedNetworkProviderAllowed" => {}
                _ => return Err(PersistenceError::InvalidRequest("invalid aiPolicy".into())),
            }
        }
        if let Some(days) = cache_retention_days {
            if !(1..=3650).contains(&days) {
                return Err(PersistenceError::InvalidRequest(
                    "cacheRetentionDays out of range".into(),
                ));
            }
        }

        let mut tx = self.org_tx(organization_id).await?;
        let existing = sqlx::query(
            "select ai_policy, spotlight_indexing_allowed, cache_retention_days,
                    notification_preview_allowed, require_local_auth_for_sensitive_actions
             from client_policies where organization_id = $1
             for update",
        )
        .bind(organization_id)
        .fetch_optional(&mut *tx)
        .await?;

        let (ai, spotlight, retention, preview, local_auth) = match existing {
            Some(row) => {
                let current_ai: String = row.get("ai_policy");
                (
                    ai_policy.unwrap_or(&current_ai).to_string(),
                    spotlight_indexing_allowed
                        .unwrap_or(row.get::<bool, _>("spotlight_indexing_allowed")),
                    cache_retention_days.unwrap_or(row.get::<i32, _>("cache_retention_days")),
                    notification_preview_allowed
                        .unwrap_or(row.get::<bool, _>("notification_preview_allowed")),
                    require_local_auth_for_sensitive_actions
                        .unwrap_or(row.get::<bool, _>("require_local_auth_for_sensitive_actions")),
                )
            }
            None => (
                ai_policy.unwrap_or("onDeviceOnly").to_string(),
                spotlight_indexing_allowed.unwrap_or(false),
                cache_retention_days.unwrap_or(90),
                notification_preview_allowed.unwrap_or(false),
                require_local_auth_for_sensitive_actions.unwrap_or(true),
            ),
        };

        sqlx::query(
            "insert into client_policies
                (organization_id, ai_policy, spotlight_indexing_allowed,
                 cache_retention_days, notification_preview_allowed,
                 require_local_auth_for_sensitive_actions)
             values ($1, $2, $3, $4, $5, $6)
             on conflict (organization_id) do update set
                ai_policy = excluded.ai_policy,
                spotlight_indexing_allowed = excluded.spotlight_indexing_allowed,
                cache_retention_days = excluded.cache_retention_days,
                notification_preview_allowed = excluded.notification_preview_allowed,
                require_local_auth_for_sensitive_actions =
                    excluded.require_local_auth_for_sensitive_actions",
        )
        .bind(organization_id)
        .bind(&ai)
        .bind(spotlight)
        .bind(retention)
        .bind(preview)
        .bind(local_auth)
        .execute(&mut *tx)
        .await?;

        // Opaque-safe: field names and enum/bool values only — no secrets.
        audit::append_in_tx(
            &mut tx,
            organization_id,
            actor_user_id,
            "policy.update",
            "clientPolicy",
            &organization_id.to_string(),
            json!({
                "aiPolicy": ai,
                "spotlightIndexingAllowed": spotlight,
                "cacheRetentionDays": retention,
                "notificationPreviewAllowed": preview,
                "requireLocalAuthForSensitiveActions": local_auth,
            }),
        )
        .await?;

        tx.commit().await?;
        Ok(json!({
            "aiPolicy": ai,
            "spotlightIndexingAllowed": spotlight,
            "cacheRetentionDays": retention,
            "notificationPreviewAllowed": preview,
            "requireLocalAuthForSensitiveActions": local_auth,
        }))
    }
}

fn default_policy_json() -> Value {
    json!({
        "aiPolicy": "onDeviceOnly",
        "spotlightIndexingAllowed": false,
        "cacheRetentionDays": 90,
        "notificationPreviewAllowed": false,
        "requireLocalAuthForSensitiveActions": true,
    })
}

fn policy_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "aiPolicy": row.get::<String, _>("ai_policy"),
        "spotlightIndexingAllowed": row.get::<bool, _>("spotlight_indexing_allowed"),
        "cacheRetentionDays": row.get::<i32, _>("cache_retention_days"),
        "notificationPreviewAllowed": row.get::<bool, _>("notification_preview_allowed"),
        "requireLocalAuthForSensitiveActions":
            row.get::<bool, _>("require_local_auth_for_sensitive_actions"),
    })
}
