//! Identity, enrollment, and the rotating device-bound refresh-token scheme.
//!
//! Lifecycle:
//! 1. `ksefolio-server bootstrap` (or an administrator) mints a one-time
//!    enrollment token for a user.
//! 2. The client exchanges it for a device session, a refresh-token family,
//!    and a short-lived access token.
//! 3. Refresh rotates the token within its family. Presenting an already
//!    rotated token is treated as theft and revokes the entire family.

use chrono::{DateTime, Duration, Utc};
use ksefolio_domain::Role;
use sqlx::Row;
use uuid::Uuid;

use crate::tokens::{self, ACCESS_PREFIX, ENROLLMENT_PREFIX, REFRESH_PREFIX};
use crate::{Db, PersistenceError, Result};

pub const ACCESS_TOKEN_TTL_SECONDS: i64 = 900;
const REFRESH_TOKEN_TTL_DAYS: i64 = 60;
const ENROLLMENT_TTL_HOURS: i64 = 24;

pub struct IssuedTokens {
    pub access_token: String,
    pub expires_in: i64,
    pub refresh_token: String,
    pub device_session_id: Uuid,
}

pub struct AuthenticatedSession {
    pub user_id: Uuid,
    pub device_session_id: Uuid,
}

pub struct Membership {
    pub organization_id: Uuid,
    pub organization_name: String,
    pub organization_nip: Option<String>,
    pub role: Role,
}

impl Db {
    pub async fn create_user(&self, subject: &str, display_name: &str) -> Result<Uuid> {
        let row = sqlx::query(
            "insert into users (subject, display_name) values ($1, $2)
             on conflict (subject) do update set display_name = excluded.display_name
             returning id",
        )
        .bind(subject)
        .bind(display_name)
        .fetch_one(self.pool())
        .await?;
        Ok(row.get("id"))
    }

    pub async fn create_organization(&self, name: &str, nip: Option<&str>) -> Result<Uuid> {
        let mut tx = self.pool().begin().await?;
        let row = sqlx::query("insert into organizations (name, nip) values ($1, $2) returning id")
            .bind(name)
            .bind(nip)
            .fetch_one(&mut *tx)
            .await?;
        let organization_id: Uuid = row.get("id");
        sqlx::query(
            "insert into client_policies (organization_id) values ($1)
             on conflict do nothing",
        )
        .bind(organization_id)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
        Ok(organization_id)
    }

    pub async fn add_member(&self, organization_id: Uuid, user_id: Uuid, role: Role) -> Result<()> {
        sqlx::query(
            "insert into organization_members (organization_id, user_id, role)
             values ($1, $2, $3)
             on conflict (organization_id, user_id) do update set role = excluded.role",
        )
        .bind(organization_id)
        .bind(user_id)
        .bind(role.as_str())
        .execute(self.pool())
        .await?;
        Ok(())
    }

    /// Mints a one-time enrollment token. Returned plaintext is shown once.
    pub async fn create_enrollment_token(&self, user_id: Uuid) -> Result<String> {
        let token = tokens::generate(ENROLLMENT_PREFIX);
        sqlx::query(
            "insert into enrollment_tokens (token_hash, user_id, expires_at)
             values ($1, $2, $3)",
        )
        .bind(tokens::hash(&token))
        .bind(user_id)
        .bind(Utc::now() + Duration::hours(ENROLLMENT_TTL_HOURS))
        .execute(self.pool())
        .await?;
        Ok(token)
    }

    /// Exchanges an enrollment token for a device session and token pair.
    pub async fn enroll_device(
        &self,
        enrollment_token: &str,
        platform: &str,
        app_version: Option<&str>,
        os_version: Option<&str>,
    ) -> Result<IssuedTokens> {
        let mut tx = self.pool().begin().await?;
        let row = sqlx::query(
            "update enrollment_tokens set used_at = now()
             where token_hash = $1 and used_at is null and expires_at > now()
             returning user_id",
        )
        .bind(tokens::hash(enrollment_token))
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::AuthRejected)?;
        let user_id: Uuid = row.get("user_id");

        let issued =
            issue_device_session(&mut tx, user_id, platform, app_version, os_version).await?;
        tx.commit().await?;
        Ok(issued)
    }

    /// Opens a device session for an already-authenticated user (OIDC app-code exchange).
    pub async fn issue_session_for_user(
        &self,
        user_id: Uuid,
        platform: &str,
        app_version: Option<&str>,
        os_version: Option<&str>,
    ) -> Result<IssuedTokens> {
        let mut tx = self.pool().begin().await?;
        let issued =
            issue_device_session(&mut tx, user_id, platform, app_version, os_version).await?;
        tx.commit().await?;
        Ok(issued)
    }

    /// Rotates a refresh token. Reuse of a rotated/revoked token revokes the
    /// whole family and rejects the request.
    pub async fn refresh_session(&self, refresh_token: &str) -> Result<IssuedTokens> {
        let mut tx = self.pool().begin().await?;
        let row = sqlx::query(
            "select id, family_id, device_session_id, user_id, expires_at,
                    rotated_at, revoked_at
             from refresh_tokens where token_hash = $1
             for update",
        )
        .bind(tokens::hash(refresh_token))
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::AuthRejected)?;

        let family_id: Uuid = row.get("family_id");
        let rotated_at: Option<DateTime<Utc>> = row.get("rotated_at");
        let revoked_at: Option<DateTime<Utc>> = row.get("revoked_at");
        let expires_at: DateTime<Utc> = row.get("expires_at");
        let device_session_id: Uuid = row.get("device_session_id");

        if rotated_at.is_some() || revoked_at.is_some() {
            sqlx::query(
                "update refresh_tokens set revoked_at = now()
                 where family_id = $1 and revoked_at is null",
            )
            .bind(family_id)
            .execute(&mut *tx)
            .await?;
            sqlx::query(
                "update device_sessions set revoked_at = now()
                 where id = $1 and revoked_at is null",
            )
            .bind(device_session_id)
            .execute(&mut *tx)
            .await?;
            tx.commit().await?;
            return Err(PersistenceError::RefreshReuse);
        }
        if expires_at <= Utc::now() {
            return Err(PersistenceError::AuthRejected);
        }

        let device_active =
            sqlx::query("select 1 as ok from device_sessions where id = $1 and revoked_at is null")
                .bind(device_session_id)
                .fetch_optional(&mut *tx)
                .await?
                .is_some();
        if !device_active {
            return Err(PersistenceError::AuthRejected);
        }

        let token_id: Uuid = row.get("id");
        sqlx::query("update refresh_tokens set rotated_at = now() where id = $1")
            .bind(token_id)
            .execute(&mut *tx)
            .await?;

        let user_id: Uuid = row.get("user_id");
        let issued = issue_token_pair(&mut tx, user_id, device_session_id, family_id).await?;
        tx.commit().await?;
        Ok(issued)
    }

    pub async fn authenticate(&self, access_token: &str) -> Result<AuthenticatedSession> {
        let row = sqlx::query(
            "select a.user_id, a.device_session_id
             from access_tokens a
             join device_sessions d on d.id = a.device_session_id
             where a.token_hash = $1 and a.expires_at > now() and d.revoked_at is null",
        )
        .bind(tokens::hash(access_token))
        .fetch_optional(self.pool())
        .await?
        .ok_or(PersistenceError::AuthRejected)?;
        Ok(AuthenticatedSession {
            user_id: row.get("user_id"),
            device_session_id: row.get("device_session_id"),
        })
    }

    pub async fn memberships(&self, user_id: Uuid) -> Result<Vec<Membership>> {
        let rows = sqlx::query(
            "select m.organization_id, m.role, o.name, o.nip
             from organization_members m
             join organizations o on o.id = m.organization_id
             where m.user_id = $1
             order by o.name",
        )
        .bind(user_id)
        .fetch_all(self.pool())
        .await?;
        Ok(rows
            .into_iter()
            .filter_map(|row| {
                Some(Membership {
                    organization_id: row.get("organization_id"),
                    organization_name: row.get("name"),
                    organization_nip: row.get("nip"),
                    role: Role::parse(row.get("role"))?,
                })
            })
            .collect())
    }

    pub async fn membership(&self, user_id: Uuid, organization_id: Uuid) -> Result<Membership> {
        self.memberships(user_id)
            .await?
            .into_iter()
            .find(|membership| membership.organization_id == organization_id)
            .ok_or(PersistenceError::NotFound)
    }
}

async fn issue_device_session(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    user_id: Uuid,
    platform: &str,
    app_version: Option<&str>,
    os_version: Option<&str>,
) -> Result<IssuedTokens> {
    let device_row = sqlx::query(
        "insert into device_sessions (user_id, platform, app_version, os_version)
         values ($1, $2, $3, $4) returning id",
    )
    .bind(user_id)
    .bind(platform)
    .bind(app_version)
    .bind(os_version)
    .fetch_one(&mut **tx)
    .await?;
    let device_session_id: Uuid = device_row.get("id");
    issue_token_pair(tx, user_id, device_session_id, Uuid::new_v4()).await
}

async fn issue_token_pair(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    user_id: Uuid,
    device_session_id: Uuid,
    family_id: Uuid,
) -> Result<IssuedTokens> {
    let refresh_token = tokens::generate(REFRESH_PREFIX);
    sqlx::query(
        "insert into refresh_tokens
            (family_id, device_session_id, user_id, token_hash, expires_at)
         values ($1, $2, $3, $4, $5)",
    )
    .bind(family_id)
    .bind(device_session_id)
    .bind(user_id)
    .bind(tokens::hash(&refresh_token))
    .bind(Utc::now() + Duration::days(REFRESH_TOKEN_TTL_DAYS))
    .execute(&mut **tx)
    .await?;

    let access_token = tokens::generate(ACCESS_PREFIX);
    sqlx::query(
        "insert into access_tokens (token_hash, user_id, device_session_id, expires_at)
         values ($1, $2, $3, $4)",
    )
    .bind(tokens::hash(&access_token))
    .bind(user_id)
    .bind(device_session_id)
    .bind(Utc::now() + Duration::seconds(ACCESS_TOKEN_TTL_SECONDS))
    .execute(&mut **tx)
    .await?;

    Ok(IssuedTokens {
        access_token,
        expires_in: ACCESS_TOKEN_TTL_SECONDS,
        refresh_token,
        device_session_id,
    })
}
