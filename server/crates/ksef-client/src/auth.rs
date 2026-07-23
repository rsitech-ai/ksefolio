//! Asynchronous XAdES authentication state machine (offline-testable).

use crate::error::KsefError;
use crate::http::{HttpRequest, HttpResponse, HttpTransport, Method, MAX_JSON_RESPONSE_BYTES};
use crate::rate_limit::RetryDirective;
use crate::warnings::SystemWarning;
use serde::{Deserialize, Serialize};
use std::time::Duration;
use zeroize::{Zeroize, ZeroizeOnDrop};

/// Bound status polling while allowing time for qualified-certificate
/// OCSP/CRL verification. KSeF documents status `100` as a normal,
/// potentially issuer-dependent wait state.
const DEFAULT_AUTH_STATUS_MAX_POLLS: usize = 300;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AuthLifecycleState {
    Idle,
    ChallengeReceived,
    SignatureSubmitted,
    WaitingForStatus,
    ReadyToRedeem,
    Active,
    Refreshing,
    Revoked,
    FailedTerminal,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthChallenge {
    pub challenge: String,
    #[serde(default)]
    pub timestamp: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthSubmitResponse {
    pub reference_number: String,
    pub authentication_token: AuthOperationToken,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthOperationToken {
    pub token: String,
    #[serde(default)]
    pub valid_until: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthStatusResponse {
    pub status: AuthStatusCode,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthStatusCode {
    pub code: i32,
    #[serde(default)]
    pub description: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RedeemedTokens {
    pub access_token: TokenValue,
    pub refresh_token: TokenValue,
}

#[derive(Clone, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
#[serde(rename_all = "camelCase")]
pub struct TokenValue {
    pub token: String,
    #[serde(default)]
    pub valid_until: Option<String>,
}

impl std::fmt::Debug for TokenValue {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("TokenValue")
            .field("token", &"<redacted>")
            .field("valid_until", &self.valid_until)
            .finish()
    }
}

#[derive(Clone)]
pub struct AuthFlowResult {
    pub state: AuthLifecycleState,
    pub reference_number: String,
    pub access_token: String,
    pub refresh_token: String,
}

pub struct AuthStateMachine<T: HttpTransport> {
    transport: T,
    base_url: String,
    pub state: AuthLifecycleState,
    max_polls: usize,
    poll_interval: Duration,
    retry_429: bool,
}

impl<T: HttpTransport> AuthStateMachine<T> {
    pub fn new(transport: T, base_url: impl Into<String>) -> Self {
        Self {
            transport,
            base_url: base_url.into().trim_end_matches('/').to_string(),
            state: AuthLifecycleState::Idle,
            max_polls: DEFAULT_AUTH_STATUS_MAX_POLLS,
            poll_interval: Duration::from_secs(1),
            retry_429: true,
        }
    }

    pub fn with_max_polls(mut self, max_polls: usize) -> Self {
        self.max_polls = max_polls.max(1);
        self
    }

    pub fn with_poll_interval(mut self, poll_interval: Duration) -> Self {
        self.poll_interval = poll_interval;
        self
    }

    pub async fn challenge(&mut self) -> Result<AuthChallenge, KsefError> {
        let response = self
            .send(Method::Post, "/auth/challenge", None, None)
            .await?;
        let challenge: AuthChallenge = serde_json::from_slice(&response.body)
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        self.state = AuthLifecycleState::ChallengeReceived;
        Ok(challenge)
    }

    pub async fn submit_xades(
        &mut self,
        signed_xml: &[u8],
    ) -> Result<AuthSubmitResponse, KsefError> {
        let response = self
            .send(
                Method::Post,
                "/auth/xades-signature",
                Some(signed_xml.to_vec()),
                Some("application/xml"),
            )
            .await?;
        let submitted: AuthSubmitResponse = serde_json::from_slice(&response.body)
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        self.state = AuthLifecycleState::SignatureSubmitted;
        Ok(submitted)
    }

    pub async fn poll_until_ready(
        &mut self,
        reference_number: &str,
        operation_token: &str,
    ) -> Result<AuthStatusResponse, KsefError> {
        self.state = AuthLifecycleState::WaitingForStatus;
        for _ in 0..self.max_polls {
            let path = format!("/auth/{reference_number}");
            let response = self
                .send_with_bearer(Method::Get, &path, None, operation_token)
                .await?;
            let status: AuthStatusResponse = serde_json::from_slice(&response.body)
                .map_err(|e| KsefError::Internal(e.to_string()))?;
            match status.status.code {
                100 => {
                    tokio::time::sleep(self.poll_interval).await;
                }
                200 => {
                    self.state = AuthLifecycleState::ReadyToRedeem;
                    return Ok(status);
                }
                code if code >= 400 => {
                    self.state = AuthLifecycleState::FailedTerminal;
                    return Err(KsefError::Internal(format!(
                        "auth failed with status {code}"
                    )));
                }
                other => {
                    self.state = AuthLifecycleState::FailedTerminal;
                    return Err(KsefError::Internal(format!(
                        "unexpected auth status {other}"
                    )));
                }
            }
        }
        self.state = AuthLifecycleState::FailedTerminal;
        Err(KsefError::Internal("auth poll exhausted".into()))
    }

    pub async fn redeem(&mut self, operation_token: &str) -> Result<RedeemedTokens, KsefError> {
        let response = self
            .send_with_bearer(Method::Post, "/auth/token/redeem", None, operation_token)
            .await?;
        let tokens: RedeemedTokens = serde_json::from_slice(&response.body)
            .map_err(|e| KsefError::Internal(e.to_string()))?;
        self.state = AuthLifecycleState::Active;
        Ok(tokens)
    }

    pub async fn run_after_signature(
        &mut self,
        signed_xml: &[u8],
    ) -> Result<AuthFlowResult, KsefError> {
        let submitted = self.submit_xades(signed_xml).await?;
        let _ = self
            .poll_until_ready(
                &submitted.reference_number,
                &submitted.authentication_token.token,
            )
            .await?;
        let tokens = self.redeem(&submitted.authentication_token.token).await?;
        Ok(AuthFlowResult {
            state: self.state.clone(),
            reference_number: submitted.reference_number,
            access_token: tokens.access_token.token.clone(),
            refresh_token: tokens.refresh_token.token.clone(),
        })
    }

    pub async fn authenticate_with_signer<F, Fut>(
        &mut self,
        sign: F,
    ) -> Result<AuthFlowResult, KsefError>
    where
        F: FnOnce(AuthChallenge) -> Fut,
        Fut: std::future::Future<Output = Result<Vec<u8>, KsefError>>,
    {
        let challenge = self.challenge().await?;
        let signed = sign(challenge).await?;
        self.run_after_signature(&signed).await
    }

    async fn send(
        &self,
        method: Method,
        path: &str,
        body: Option<Vec<u8>>,
        content_type: Option<&str>,
    ) -> Result<HttpResponse, KsefError> {
        let mut headers = vec![
            ("X-Error-Format".into(), "problem-details".into()),
            ("Accept".into(), "application/json".into()),
        ];
        if let Some(ct) = content_type {
            headers.push(("Content-Type".into(), ct.into()));
        }
        let request = HttpRequest {
            method,
            url: format!("{}{}", self.base_url, path),
            headers,
            body,
            attach_bearer: false,
        };
        self.send_handling_429(request).await
    }

    async fn send_with_bearer(
        &self,
        method: Method,
        path: &str,
        body: Option<Vec<u8>>,
        bearer: &str,
    ) -> Result<HttpResponse, KsefError> {
        let request = HttpRequest {
            method,
            url: format!("{}{}", self.base_url, path),
            headers: vec![
                ("X-Error-Format".into(), "problem-details".into()),
                ("Accept".into(), "application/json".into()),
                ("Authorization".into(), format!("Bearer {bearer}")),
            ],
            body,
            attach_bearer: true,
        };
        self.send_handling_429(request).await
    }

    async fn send_handling_429(&self, request: HttpRequest) -> Result<HttpResponse, KsefError> {
        let response = self
            .transport
            .send_with_limit(request.clone(), MAX_JSON_RESPONSE_BYTES)
            .await?;
        if response.status == 429 {
            let retry = RetryDirective::from_headers(&response.headers);
            let warnings = SystemWarning::parse_headers(&response.headers);
            if self.retry_429 {
                tokio::time::sleep(retry.after.unwrap_or(Duration::from_secs(1))).await;
                let retry_response = self
                    .transport
                    .send_with_limit(request, MAX_JSON_RESPONSE_BYTES)
                    .await?;
                if retry_response.status == 429 {
                    return Err(KsefError::RateLimited {
                        retry_after: RetryDirective::from_headers(&retry_response.headers).after,
                        warnings: SystemWarning::parse_headers(&retry_response.headers),
                        request_id: retry_response.request_id(),
                    });
                }
                return self.require_success(retry_response);
            }
            return Err(KsefError::RateLimited {
                retry_after: retry.after,
                warnings,
                request_id: response.request_id(),
            });
        }
        self.require_success(response)
    }

    fn require_success(&self, response: HttpResponse) -> Result<HttpResponse, KsefError> {
        if !(200..300).contains(&response.status) {
            let warnings = SystemWarning::parse_headers(&response.headers);
            let problem = crate::error::KsefProblem::from_body(response.status, &response.body);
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
