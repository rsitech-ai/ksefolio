//! RFC 9457 problem+json responses with stable machine-readable codes.

use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use ksefolio_persistence::PersistenceError;
use serde_json::json;

pub struct Problem {
    pub status: StatusCode,
    pub code: &'static str,
    pub detail: String,
}

impl Problem {
    pub fn new(status: StatusCode, code: &'static str, detail: impl Into<String>) -> Self {
        Self {
            status,
            code,
            detail: detail.into(),
        }
    }

    pub fn not_authenticated() -> Self {
        Self::new(
            StatusCode::UNAUTHORIZED,
            "notAuthenticated",
            "Missing or invalid access token",
        )
    }

    pub fn not_found() -> Self {
        Self::new(StatusCode::NOT_FOUND, "notFound", "Resource not found")
    }
}

impl From<PersistenceError> for Problem {
    fn from(error: PersistenceError) -> Self {
        match error {
            PersistenceError::NotFound => Self::not_found(),
            PersistenceError::AuthRejected => Self::not_authenticated(),
            PersistenceError::RefreshReuse => Self::new(
                StatusCode::UNAUTHORIZED,
                "sessionRevoked",
                "Refresh token reuse detected; session family revoked",
            ),
            PersistenceError::Conflict => Self::new(
                StatusCode::CONFLICT,
                "RESOURCE_VERSION_CONFLICT",
                "Resource version conflict",
            ),
            PersistenceError::InvalidRequest(detail) => {
                Self::new(StatusCode::BAD_REQUEST, "invalidRequest", detail)
            }
            PersistenceError::FxMismatch { bank_currency, invoice_currency } => Self::new(
                StatusCode::UNPROCESSABLE_ENTITY,
                "fxMismatch",
                format!("Bank currency {bank_currency} does not match invoice currency {invoice_currency}; allocation requires matching currencies (no FX conversion)"),
            ),
            PersistenceError::Database(source) => {
                tracing::error!(error = %source, "database failure");
                Self::new(
                    StatusCode::SERVICE_UNAVAILABLE,
                    "serviceUnavailable",
                    "Storage temporarily unavailable",
                )
            }
            PersistenceError::Migration(source) => {
                tracing::error!(error = %source, "migration failure");
                Self::new(
                    StatusCode::SERVICE_UNAVAILABLE,
                    "serviceUnavailable",
                    "Storage temporarily unavailable",
                )
            }
        }
    }
}

impl IntoResponse for Problem {
    fn into_response(self) -> Response {
        let body = json!({
            "type": "about:blank",
            "title": self.code,
            "status": self.status.as_u16(),
            "code": self.code,
            "detail": self.detail,
        });
        (
            self.status,
            [(header::CONTENT_TYPE, "application/problem+json")],
            body.to_string(),
        )
            .into_response()
    }
}
