//! Organization membership listing and role changes.

use ksefolio_domain::Role;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::audit;
use crate::{Db, PersistenceError, Result};

impl Db {
    /// Members of one organization (email + role). Ordered by display name.
    pub async fn list_organization_members(&self, organization_id: Uuid) -> Result<Value> {
        let rows = sqlx::query(
            "select m.user_id, u.email, u.display_name, m.role, m.created_at
               from organization_members m
               join users u on u.id = m.user_id
              where m.organization_id = $1
              order by u.display_name asc, u.email asc nulls last, m.user_id asc",
        )
        .bind(organization_id)
        .fetch_all(self.pool())
        .await?;

        let members: Vec<Value> = rows
            .into_iter()
            .map(|row| {
                json!({
                    "userID": row.get::<Uuid, _>("user_id").to_string(),
                    "email": row.get::<Option<String>, _>("email"),
                    "displayName": row.get::<String, _>("display_name"),
                    "role": row.get::<String, _>("role"),
                    "createdAt": row
                        .get::<chrono::DateTime<chrono::Utc>, _>("created_at")
                        .to_rfc3339(),
                })
            })
            .collect();

        Ok(json!({ "members": members }))
    }

    /// Change a member's role. Caller must enforce `organization.manage`.
    ///
    /// Guards: target must exist; org always keeps ≥1 owner;
    /// only an existing owner may assign the owner role.
    pub async fn update_member_role(
        &self,
        organization_id: Uuid,
        actor_user_id: Uuid,
        actor_role: Role,
        target_user_id: Uuid,
        new_role: Role,
    ) -> Result<Value> {
        if new_role == Role::Owner && actor_role != Role::Owner {
            return Err(PersistenceError::InvalidRequest(
                "Only an owner may assign the owner role".into(),
            ));
        }

        let mut tx = self.pool().begin().await?;

        let current: Option<String> = sqlx::query_scalar(
            "select role from organization_members
              where organization_id = $1 and user_id = $2
              for update",
        )
        .bind(organization_id)
        .bind(target_user_id)
        .fetch_optional(&mut *tx)
        .await?;

        let Some(previous_role) = current else {
            return Err(PersistenceError::NotFound);
        };

        if previous_role == Role::Owner.as_str() && new_role != Role::Owner {
            let owner_count: i64 = sqlx::query_scalar(
                "select count(*)::bigint from organization_members
                  where organization_id = $1 and role = 'owner'",
            )
            .bind(organization_id)
            .fetch_one(&mut *tx)
            .await?;
            if owner_count <= 1 {
                return Err(PersistenceError::InvalidRequest(
                    "Cannot demote the last owner".into(),
                ));
            }
        }

        sqlx::query(
            "update organization_members set role = $3
              where organization_id = $1 and user_id = $2",
        )
        .bind(organization_id)
        .bind(target_user_id)
        .bind(new_role.as_str())
        .execute(&mut *tx)
        .await?;

        let row = sqlx::query(
            "select m.user_id, u.email, u.display_name, m.role, m.created_at
               from organization_members m
               join users u on u.id = m.user_id
              where m.organization_id = $1 and m.user_id = $2",
        )
        .bind(organization_id)
        .bind(target_user_id)
        .fetch_one(&mut *tx)
        .await?;

        tx.commit().await?;

        let _ = self
            .append_audit_event(
                organization_id,
                Some(actor_user_id),
                audit::action::MEMBER_ROLE_CHANGE,
                "organization_member",
                &target_user_id.to_string(),
                json!({
                    "previousRole": previous_role,
                    "role": new_role.as_str(),
                }),
            )
            .await?;

        Ok(json!({
            "userID": row.get::<Uuid, _>("user_id").to_string(),
            "email": row.get::<Option<String>, _>("email"),
            "displayName": row.get::<String, _>("display_name"),
            "role": row.get::<String, _>("role"),
            "createdAt": row
                .get::<chrono::DateTime<chrono::Utc>, _>("created_at")
                .to_rfc3339(),
        }))
    }
}
