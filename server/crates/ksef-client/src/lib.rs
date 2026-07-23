//! KSeF HTTP client boundaries: environments, retry/warning mapping, export APIs.
//!
//! Transport is trait-based so unit tests prove 429 / `X-System-Warning` handling
//! without a live network. `ReqwestTransport` covers live MF calls.

#![forbid(unsafe_code)]
// ponytail: KsefError::Http/RateLimited ~130B; box variants before growing live surfaces.
#![allow(clippy::result_large_err)]

pub mod auth;
pub mod bearer;
pub mod download;
pub mod encryption;
pub mod environment;
pub mod error;
pub mod exports;
pub mod http;
pub mod public_keys;
pub mod rate_limit;
pub mod reqwest_transport;
pub mod warnings;

pub use auth::{AuthChallenge, AuthFlowResult, AuthLifecycleState, AuthStateMachine};
pub use bearer::BearerTransport;
pub use download::{poll_export_until_ready, verify_part_hash, HashVerifyingDownloader};
pub use encryption::{wrap_aes_key_oaep_sha256, ExportEncryptionMaterial};
pub use environment::{KsefEnvironment, ENV_KSEF_ENV};
pub use error::{KsefError, KsefProblem};
pub use exports::{
    CompressionType, DownloadedPart, ExportDateRange, ExportDownloader, ExportEncryption,
    ExportFilters, ExportPart, ExportStatus, InvoiceExportRequest, InvoiceExportResponse,
    InvoiceExportStatusResponse, InvoicePackage, InvoiceQueryDateRange, InvoiceQueryDateType,
    InvoiceQueryFilters, InvoiceQuerySubjectType, StartExportBody, StatusInfo,
};
pub use http::{
    HttpRequest, HttpResponse, HttpTransport, Method, DEFAULT_MAX_RESPONSE_BYTES,
    MAX_JSON_RESPONSE_BYTES,
};
pub use public_keys::{
    is_public_key_rotation_rejection, retry_once_after_public_key_rotation, KeyError, KeyPurpose,
    KsefPublicKey, KsefPublicKeyCatalog,
};
pub use rate_limit::RetryDirective;
pub use reqwest_transport::ReqwestTransport;
pub use warnings::SystemWarning;

use async_trait::async_trait;
use std::time::Duration;

/// High-level KSeF API surface used by sync orchestration.
#[async_trait]
pub trait KsefClient: Send + Sync {
    async fn auth_challenge(&self) -> Result<serde_json::Value, KsefError>;
    async fn start_invoice_export(
        &self,
        body: &StartExportBody,
    ) -> Result<InvoiceExportResponse, KsefError>;
    async fn get_invoice_export(&self, reference_number: &str) -> Result<ExportStatus, KsefError>;
    async fn get_public_key_certificates(&self) -> Result<Vec<KsefPublicKey>, KsefError>;
}

/// Default client that maps transport responses into typed errors/warnings.
pub struct TransportKsefClient<T: HttpTransport> {
    transport: T,
    base_url: String,
}

impl<T: HttpTransport> TransportKsefClient<T> {
    pub fn new(transport: T, base_url: impl Into<String>) -> Self {
        Self {
            transport,
            base_url: base_url.into().trim_end_matches('/').to_string(),
        }
    }

    pub fn for_environment(transport: T, env: KsefEnvironment) -> Self {
        Self::new(transport, env.base_url())
    }

    async fn send_json(
        &self,
        method: Method,
        path: &str,
        body: Option<&serde_json::Value>,
        attach_bearer: bool,
    ) -> Result<HttpResponse, KsefError> {
        let url = format!("{}{}", self.base_url, path);
        let mut headers = vec![
            ("X-Error-Format".into(), "problem-details".into()),
            ("Accept".into(), "application/json".into()),
        ];
        let body_bytes = if let Some(value) = body {
            headers.push(("Content-Type".into(), "application/json".into()));
            Some(serde_json::to_vec(value).map_err(|e| KsefError::Internal(e.to_string()))?)
        } else {
            None
        };
        let request = HttpRequest {
            method,
            url,
            headers,
            body: body_bytes,
            attach_bearer,
        };
        let response = self
            .transport
            .send_with_limit(request, MAX_JSON_RESPONSE_BYTES)
            .await?;
        if response.status == 429 {
            let retry = RetryDirective::from_headers(&response.headers);
            let warnings = SystemWarning::parse_headers(&response.headers);
            return Err(KsefError::RateLimited {
                retry_after: retry.after,
                warnings,
                request_id: response.request_id(),
            });
        }
        if !(200..300).contains(&response.status) {
            let warnings = SystemWarning::parse_headers(&response.headers);
            let mut problem = KsefProblem::from_body(response.status, &response.body);
            if problem.code.is_none() {
                problem.code = serde_json::from_slice::<serde_json::Value>(&response.body)
                    .ok()
                    .and_then(|value| {
                        value
                            .get("errors")
                            .and_then(|errors| errors.as_array())
                            .and_then(|errors| {
                                errors
                                    .iter()
                                    .find(|error| {
                                        error
                                            .get("code")
                                            .is_some_and(|code| code.as_i64() == Some(21_470))
                                    })
                                    .or_else(|| errors.first())
                            })
                            .and_then(|error| error.get("code"))
                            .and_then(|code| {
                                code.as_str()
                                    .map(str::to_owned)
                                    .or_else(|| code.as_i64().map(|code| code.to_string()))
                            })
                    });
            }
            return Err(KsefError::Http {
                status: response.status,
                problem,
                warnings,
                request_id: response.request_id(),
            });
        }
        Ok(response)
    }
}

#[async_trait]
impl<T: HttpTransport> KsefClient for TransportKsefClient<T> {
    async fn auth_challenge(&self) -> Result<serde_json::Value, KsefError> {
        let response = self
            .send_json(Method::Post, "/auth/challenge", None, false)
            .await?;
        serde_json::from_slice(&response.body).map_err(|e| KsefError::Internal(e.to_string()))
    }

    async fn start_invoice_export(
        &self,
        body: &StartExportBody,
    ) -> Result<InvoiceExportResponse, KsefError> {
        let value = serde_json::to_value(body).map_err(|e| KsefError::Internal(e.to_string()))?;
        let response = self
            .send_json(Method::Post, "/invoices/exports", Some(&value), true)
            .await?;
        serde_json::from_slice(&response.body).map_err(|e| KsefError::Internal(e.to_string()))
    }

    async fn get_invoice_export(&self, reference_number: &str) -> Result<ExportStatus, KsefError> {
        let path = format!("/invoices/exports/{reference_number}");
        let response = self.send_json(Method::Get, &path, None, true).await?;
        serde_json::from_slice(&response.body).map_err(|e| KsefError::Internal(e.to_string()))
    }

    async fn get_public_key_certificates(&self) -> Result<Vec<KsefPublicKey>, KsefError> {
        let response = self
            .send_json(
                Method::Get,
                "/security/public-key-certificates",
                None,
                false,
            )
            .await?;
        serde_json::from_slice(&response.body).map_err(|e| KsefError::Internal(e.to_string()))
    }
}

/// Bounded sleep helper for callers that honor `Retry-After`.
pub fn capped_retry_delay(directive: &RetryDirective, attempt: u32, max: Duration) -> Duration {
    let base = directive.after.unwrap_or(Duration::from_secs(1));
    // ponytail: simple exponential backoff without jitter; upgrade to full-jitter when live TEST load-tested.
    let exp = base.saturating_mul(2u32.saturating_pow(attempt.min(6)));
    exp.min(max)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    struct FakeTransport {
        responses: Arc<Mutex<Vec<HttpResponse>>>,
        requests: Arc<Mutex<Vec<HttpRequest>>>,
    }

    #[async_trait]
    impl HttpTransport for FakeTransport {
        async fn send(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
            self.requests.lock().unwrap().push(request);
            self.responses
                .lock()
                .unwrap()
                .pop()
                .ok_or_else(|| KsefError::Internal("no canned response".into()))
        }
    }

    #[tokio::test]
    async fn maps_retry_after_and_system_warning() {
        let transport = FakeTransport {
            responses: Arc::new(Mutex::new(vec![HttpResponse {
                status: 429,
                headers: vec![
                    ("Retry-After".into(), "30".into()),
                    (
                        "X-System-Warning".into(),
                        "[KEY_ROTATION]: refresh keys".into(),
                    ),
                ],
                body: Vec::new(),
            }])),
            requests: Arc::new(Mutex::new(Vec::new())),
        };
        let client = TransportKsefClient::new(transport, "https://example.test/v2");
        let error = client.auth_challenge().await.unwrap_err();
        assert_eq!(error.retry_after(), Some(Duration::from_secs(30)));
        assert_eq!(error.system_warnings()[0].code, "KEY_ROTATION");
        assert!(error.system_warnings()[0].message.contains("refresh keys"));
    }

    #[tokio::test]
    async fn export_request_uses_permanent_storage_hwm_and_key_id() {
        let body = StartExportBody::permanent_storage_hwm(
            "2026-07-01T00:00:00Z",
            "QIoAK/Yc3s27Z4t3SZY4Mhp8JNLH7Vl4N3lNlJAEig8=",
            "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
            "AQIDBAUGBwgJCgsMDQ4PEA==",
        );
        let transport = FakeTransport {
            responses: Arc::new(Mutex::new(vec![HttpResponse {
                status: 202,
                headers: vec![],
                body: br#"{"referenceNumber":"exp-1"}"#.to_vec(),
            }])),
            requests: Arc::new(Mutex::new(Vec::new())),
        };
        let requests = Arc::clone(&transport.requests);
        let client = TransportKsefClient::new(transport, "https://example.test/v2");
        let response = client.start_invoice_export(&body).await.unwrap();
        assert_eq!(response.reference_number, "exp-1");
        let sent = &requests.lock().unwrap()[0];
        let json: serde_json::Value = serde_json::from_slice(sent.body.as_ref().unwrap()).unwrap();
        assert_eq!(json["filters"]["dateRange"]["dateType"], "PermanentStorage");
        assert_eq!(
            json["filters"]["dateRange"]["restrictToPermanentStorageHwmDate"],
            true
        );
        assert_eq!(json["filters"]["subjectType"], "Subject2");
        assert_eq!(
            json["encryption"]["publicKeyId"].as_str().unwrap().len(),
            44
        );
        assert!(sent
            .headers
            .iter()
            .any(|(k, v)| k.eq_ignore_ascii_case("X-Error-Format") && v == "problem-details"));
    }
}
