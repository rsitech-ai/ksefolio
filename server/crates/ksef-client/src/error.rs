//! Typed KSeF client errors. Response bodies are never logged here.

use crate::warnings::SystemWarning;
use std::time::Duration;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KsefProblem {
    pub status: u16,
    pub title: Option<String>,
    pub detail: Option<String>,
    pub code: Option<String>,
}

impl KsefProblem {
    pub fn from_body(status: u16, body: &[u8]) -> Self {
        let value: serde_json::Value = serde_json::from_slice(body).unwrap_or_default();
        Self {
            status,
            title: value
                .get("title")
                .and_then(|v| v.as_str())
                .map(str::to_string),
            detail: value
                .get("detail")
                .and_then(|v| v.as_str())
                .map(str::to_string),
            code: value
                .get("code")
                .or_else(|| value.get("type"))
                .and_then(|v| v.as_str())
                .map(str::to_string),
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum KsefError {
    #[error("rate limited")]
    RateLimited {
        retry_after: Option<Duration>,
        warnings: Vec<SystemWarning>,
        request_id: Option<String>,
    },
    #[error("http {status}")]
    Http {
        status: u16,
        problem: KsefProblem,
        warnings: Vec<SystemWarning>,
        request_id: Option<String>,
    },
    #[error("{0}")]
    Internal(String),
}

impl KsefError {
    pub fn retry_after(&self) -> Option<Duration> {
        match self {
            Self::RateLimited { retry_after, .. } => *retry_after,
            _ => None,
        }
    }

    pub fn system_warnings(&self) -> &[SystemWarning] {
        match self {
            Self::RateLimited { warnings, .. } | Self::Http { warnings, .. } => warnings,
            Self::Internal(_) => &[],
        }
    }
}
