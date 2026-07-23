//! Durable client change feed reads. The feed is written exclusively by
//! database triggers, so every invoice mutation is guaranteed to appear.

use serde_json::Value;
use sqlx::Row;
use uuid::Uuid;

use crate::{Db, PersistenceError, Result};

pub struct ChangeRow {
    pub sequence: i64,
    pub resource_type: String,
    pub resource_id: String,
    pub operation: String,
    pub resource_version: String,
    pub payload: Option<Value>,
}

pub struct ChangeFeedPage {
    pub changes: Vec<ChangeRow>,
    pub next_cursor: String,
    pub high_water_mark: String,
}

impl Db {
    pub async fn change_feed(
        &self,
        organization_id: Uuid,
        cursor: Option<&str>,
        limit: i64,
    ) -> Result<ChangeFeedPage> {
        let after: i64 = cursor
            .map(str::parse)
            .transpose()
            .map_err(|_| PersistenceError::InvalidRequest("invalid cursor".into()))?
            .unwrap_or(0);

        let mut tx = self.org_tx(organization_id).await?;
        let rows = sqlx::query(
            "select sequence, resource_type, resource_id, operation,
                    resource_version, payload
             from change_log
             where organization_id = $1 and sequence > $2
             order by sequence
             limit $3",
        )
        .bind(organization_id)
        .bind(after)
        .bind(limit)
        .fetch_all(&mut *tx)
        .await?;

        let high_water_mark: i64 = sqlx::query(
            "select coalesce(max(sequence), 0) as hwm
             from change_log where organization_id = $1",
        )
        .bind(organization_id)
        .fetch_one(&mut *tx)
        .await?
        .get("hwm");
        tx.commit().await?;

        let next = rows
            .last()
            .map(|row| row.get::<i64, _>("sequence"))
            .unwrap_or(after);
        Ok(ChangeFeedPage {
            changes: rows
                .into_iter()
                .map(|row| ChangeRow {
                    sequence: row.get("sequence"),
                    resource_type: row.get("resource_type"),
                    resource_id: row.get("resource_id"),
                    operation: row.get("operation"),
                    resource_version: row.get("resource_version"),
                    payload: row.get("payload"),
                })
                .collect(),
            next_cursor: next.to_string(),
            high_water_mark: high_water_mark.max(after).to_string(),
        })
    }
}
