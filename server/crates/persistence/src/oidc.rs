//! OIDC login requests and one-time application authorization codes.
//!
//! Flow: authorize stores a login request → IdP/dev callback binds a user →
//! a single-use app code is minted → `/v1/auth/token` exchanges it (with PKCE)
//! for a device-bound refresh family.

use chrono::{DateTime, Duration, Utc};
use sqlx::Row;
use uuid::Uuid;

use crate::tokens::{self, APP_CODE_PREFIX};
use crate::{Db, PersistenceError, Result};

const LOGIN_TTL_MINUTES: i64 = 10;
const APP_CODE_TTL_MINUTES: i64 = 5;

pub struct OidcLoginRequest {
    pub id: Uuid,
    pub client_state: String,
    pub code_challenge: String,
    pub code_challenge_method: String,
    pub redirect_uri: String,
    pub nonce: Option<String>,
    pub platform: String,
    pub expires_at: DateTime<Utc>,
    pub completed_at: Option<DateTime<Utc>>,
    pub user_id: Option<Uuid>,
}

pub struct DeviceSessionSummary {
    pub id: Uuid,
    pub platform: String,
    pub created_at: DateTime<Utc>,
    pub revoked_at: Option<DateTime<Utc>>,
}

impl Db {
    pub async fn create_oidc_login(
        &self,
        client_state: &str,
        code_challenge: &str,
        code_challenge_method: &str,
        redirect_uri: &str,
        nonce: Option<&str>,
        platform: &str,
    ) -> Result<Uuid> {
        if code_challenge_method != "S256" {
            return Err(PersistenceError::InvalidRequest(
                "code_challenge_method must be S256".into(),
            ));
        }
        let row = sqlx::query(
            "insert into oidc_login_requests
                (client_state, code_challenge, code_challenge_method, redirect_uri,
                 nonce, platform, expires_at)
             values ($1, $2, $3, $4, $5, $6, $7)
             returning id",
        )
        .bind(client_state)
        .bind(code_challenge)
        .bind(code_challenge_method)
        .bind(redirect_uri)
        .bind(nonce)
        .bind(platform)
        .bind(Utc::now() + Duration::minutes(LOGIN_TTL_MINUTES))
        .fetch_one(self.pool())
        .await?;
        Ok(row.get("id"))
    }

    pub async fn oidc_login(&self, id: Uuid) -> Result<OidcLoginRequest> {
        let row = sqlx::query(
            "select id, client_state, code_challenge, code_challenge_method, redirect_uri,
                    nonce, platform, expires_at, completed_at, user_id
             from oidc_login_requests where id = $1",
        )
        .bind(id)
        .fetch_optional(self.pool())
        .await?
        .ok_or(PersistenceError::NotFound)?;
        Ok(row_to_login(row))
    }

    /// Binds a completed IdP/dev login to a user and mints a one-time app code.
    pub async fn complete_oidc_login(
        &self,
        login_id: Uuid,
        user_id: Uuid,
    ) -> Result<(String, OidcLoginRequest)> {
        let mut tx = self.pool().begin().await?;
        let row = sqlx::query(
            "select id, client_state, code_challenge, code_challenge_method, redirect_uri,
                    nonce, platform, expires_at, completed_at, user_id
             from oidc_login_requests where id = $1 for update",
        )
        .bind(login_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::NotFound)?;
        let login = row_to_login(row);
        if login.expires_at <= Utc::now() {
            return Err(PersistenceError::AuthRejected);
        }
        if login.completed_at.is_some() {
            return Err(PersistenceError::AuthRejected);
        }

        sqlx::query(
            "update oidc_login_requests
             set completed_at = now(), user_id = $2
             where id = $1",
        )
        .bind(login_id)
        .bind(user_id)
        .execute(&mut *tx)
        .await?;

        let app_code = tokens::generate(APP_CODE_PREFIX);
        sqlx::query(
            "insert into oidc_app_codes
                (code_hash, login_request_id, user_id, redirect_uri, code_challenge, platform, expires_at)
             values ($1, $2, $3, $4, $5, $6, $7)",
        )
        .bind(tokens::hash(&app_code))
        .bind(login_id)
        .bind(user_id)
        .bind(&login.redirect_uri)
        .bind(&login.code_challenge)
        .bind(&login.platform)
        .bind(Utc::now() + Duration::minutes(APP_CODE_TTL_MINUTES))
        .execute(&mut *tx)
        .await?;

        tx.commit().await?;
        Ok((app_code, login))
    }

    /// Consumes an app code after PKCE verification; returns user + platform.
    pub async fn consume_oidc_app_code(
        &self,
        app_code: &str,
        code_verifier: &str,
        redirect_uri: &str,
    ) -> Result<(Uuid, String)> {
        let mut tx = self.pool().begin().await?;
        let row = sqlx::query(
            "select code_hash, user_id, redirect_uri, code_challenge, platform, expires_at, used_at
             from oidc_app_codes where code_hash = $1 for update",
        )
        .bind(tokens::hash(app_code))
        .fetch_optional(&mut *tx)
        .await?
        .ok_or(PersistenceError::AuthRejected)?;

        let used_at: Option<DateTime<Utc>> = row.get("used_at");
        let expires_at: DateTime<Utc> = row.get("expires_at");
        if used_at.is_some() || expires_at <= Utc::now() {
            return Err(PersistenceError::AuthRejected);
        }

        let stored_redirect: String = row.get("redirect_uri");
        if stored_redirect != redirect_uri {
            return Err(PersistenceError::AuthRejected);
        }

        let challenge: String = row.get("code_challenge");
        if !verify_s256(code_verifier, &challenge) {
            return Err(PersistenceError::AuthRejected);
        }

        sqlx::query("update oidc_app_codes set used_at = now() where code_hash = $1")
            .bind(tokens::hash(app_code))
            .execute(&mut *tx)
            .await?;

        let user_id: Uuid = row.get("user_id");
        let platform: String = row.get("platform");
        tx.commit().await?;
        Ok((user_id, platform))
    }

    pub async fn list_device_sessions(&self, user_id: Uuid) -> Result<Vec<DeviceSessionSummary>> {
        let rows = sqlx::query(
            "select id, platform, created_at, revoked_at
             from device_sessions
             where user_id = $1
             order by created_at desc",
        )
        .bind(user_id)
        .fetch_all(self.pool())
        .await?;
        Ok(rows
            .into_iter()
            .map(|row| DeviceSessionSummary {
                id: row.get("id"),
                platform: row.get("platform"),
                created_at: row.get("created_at"),
                revoked_at: row.get("revoked_at"),
            })
            .collect())
    }
}

fn row_to_login(row: sqlx::postgres::PgRow) -> OidcLoginRequest {
    OidcLoginRequest {
        id: row.get("id"),
        client_state: row.get("client_state"),
        code_challenge: row.get("code_challenge"),
        code_challenge_method: row.get("code_challenge_method"),
        redirect_uri: row.get("redirect_uri"),
        nonce: row.get("nonce"),
        platform: row.get("platform"),
        expires_at: row.get("expires_at"),
        completed_at: row.get("completed_at"),
        user_id: row.get("user_id"),
    }
}

/// RFC 7636 S256: BASE64URL-ENCODE(SHA256(ASCII(code_verifier))) == challenge.
pub fn verify_s256(code_verifier: &str, challenge: &str) -> bool {
    use base64::engine::general_purpose::URL_SAFE_NO_PAD;
    use base64::Engine;
    use sha2::{Digest, Sha256};

    if !(43..=128).contains(&code_verifier.len()) {
        return false;
    }
    if !code_verifier
        .bytes()
        .all(|b| matches!(b, b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~'))
    {
        return false;
    }
    let digest = Sha256::digest(code_verifier.as_bytes());
    let computed = URL_SAFE_NO_PAD.encode(digest);
    computed == challenge
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn s256_matches_known_vector() {
        // RFC 7636 appendix B
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
        let challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
        assert!(verify_s256(verifier, challenge));
        assert!(!verify_s256(verifier, "wrong"));
        assert!(!verify_s256("short", challenge));
    }
}
