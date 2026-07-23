//! Device session updates and revocation.

use chrono::{DateTime, Utc};
use serde_json::json;
use sqlx::Row;
use uuid::Uuid;

use crate::audit;
use crate::{Db, PersistenceError, Result};

pub struct DeviceRecord {
    pub id: Uuid,
    pub platform: String,
    pub created_at: DateTime<Utc>,
}

impl Db {
    pub async fn update_device(
        &self,
        user_id: Uuid,
        device_session_id: Uuid,
        push_token: Option<&str>,
        app_version: Option<&str>,
        os_version: Option<&str>,
    ) -> Result<DeviceRecord> {
        let row = sqlx::query(
            "update device_sessions set
                 push_token = coalesce($3, push_token),
                 app_version = coalesce($4, app_version),
                 os_version = coalesce($5, os_version)
             where id = $1 and user_id = $2 and revoked_at is null
             returning id, platform, created_at",
        )
        .bind(device_session_id)
        .bind(user_id)
        .bind(push_token)
        .bind(app_version)
        .bind(os_version)
        .fetch_optional(self.pool())
        .await?
        .ok_or(PersistenceError::NotFound)?;
        Ok(DeviceRecord {
            id: row.get("id"),
            platform: row.get("platform"),
            created_at: row.get("created_at"),
        })
    }

    /// Revokes the device session, its refresh families, and access tokens.
    /// When `organization_id` is set, appends an opaque-safe audit event.
    pub async fn revoke_device(
        &self,
        user_id: Uuid,
        device_session_id: Uuid,
        organization_id: Option<Uuid>,
        actor_user_id: Option<Uuid>,
    ) -> Result<()> {
        let mut tx = self.pool().begin().await?;
        let updated = sqlx::query(
            "update device_sessions set revoked_at = now()
             where id = $1 and user_id = $2 and revoked_at is null",
        )
        .bind(device_session_id)
        .bind(user_id)
        .execute(&mut *tx)
        .await?;
        if updated.rows_affected() == 0 {
            return Err(PersistenceError::NotFound);
        }
        sqlx::query(
            "update refresh_tokens set revoked_at = now()
             where device_session_id = $1 and revoked_at is null",
        )
        .bind(device_session_id)
        .execute(&mut *tx)
        .await?;
        sqlx::query("delete from access_tokens where device_session_id = $1")
            .bind(device_session_id)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;

        if let Some(organization_id) = organization_id {
            let mut org_tx = self.org_tx(organization_id).await?;
            audit::append_in_tx(
                &mut org_tx,
                organization_id,
                actor_user_id.or(Some(user_id)),
                "device.revoke",
                "deviceSession",
                &device_session_id.to_string(),
                json!({}),
            )
            .await?;
            org_tx.commit().await?;
        }
        Ok(())
    }
}
