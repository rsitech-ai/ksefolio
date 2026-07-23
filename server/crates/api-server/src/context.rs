//! Authenticated request context: Bearer token to user, device session, and a
//! validated organization membership. Organization selection comes from the
//! `X-KSeF-Organization` header but is only honored when the session actually
//! belongs to that organization — the header alone is never trusted.

use axum::extract::FromRequestParts;
use axum::http::request::Parts;
use ksefolio_domain::Role;
use ksefolio_persistence::auth::Membership;
use uuid::Uuid;

use crate::problem::Problem;
use crate::AppState;

/// Bearer-authenticated user without organization scope (session management).
pub struct UserContext {
    pub user_id: Uuid,
    pub device_session_id: Uuid,
}

impl FromRequestParts<AppState> for UserContext {
    type Rejection = Problem;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let token = bearer_token(parts)?;
        let session = state.db.authenticate(token).await.map_err(Problem::from)?;
        Ok(UserContext {
            user_id: session.user_id,
            device_session_id: session.device_session_id,
        })
    }
}

pub struct OrgContext {
    pub user_id: Uuid,
    pub device_session_id: Uuid,
    pub organization_id: Uuid,
    pub role: Role,
    pub memberships: Vec<Membership>,
}

impl FromRequestParts<AppState> for OrgContext {
    type Rejection = Problem;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let token = bearer_token(parts)?;

        let session = state.db.authenticate(token).await.map_err(Problem::from)?;
        let memberships = state
            .db
            .memberships(session.user_id)
            .await
            .map_err(Problem::from)?;

        let requested: Option<Uuid> = parts
            .headers
            .get("x-ksef-organization")
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.parse().ok());

        let membership = match requested {
            Some(organization_id) => memberships
                .iter()
                .find(|membership| membership.organization_id == organization_id)
                .ok_or_else(|| {
                    Problem::new(
                        axum::http::StatusCode::FORBIDDEN,
                        "notAuthorized",
                        "Session does not belong to the requested organization",
                    )
                })?,
            None => memberships.first().ok_or_else(|| {
                Problem::new(
                    axum::http::StatusCode::FORBIDDEN,
                    "notAuthorized",
                    "User belongs to no organization",
                )
            })?,
        };

        Ok(OrgContext {
            user_id: session.user_id,
            device_session_id: session.device_session_id,
            organization_id: membership.organization_id,
            role: membership.role,
            memberships,
        })
    }
}

fn bearer_token(parts: &Parts) -> Result<&str, Problem> {
    parts
        .headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "))
        .ok_or_else(Problem::not_authenticated)
}
