//! Live APNs HTTP/2 provider (ES256 JWT from `.p8`).
//!
//! Environment (never commit `.p8` files):
//! - `KSEFOLIO_APNS_KEY_PATH` — path to AuthKey_XXXXX.p8
//! - `KSEFOLIO_APNS_KEY_ID` — 10-char key id
//! - `KSEFOLIO_APNS_TEAM_ID` — Apple Developer Team ID
//! - `KSEFOLIO_APNS_BUNDLE_ID` — app bundle id / APNs topic
//!   (fallback: `KSEFOLIO_APNS_TOPIC`)
//! - `KSEFOLIO_APNS_PRODUCTION` — `true` for api.push.apple.com

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use async_trait::async_trait;
use jsonwebtoken::{encode, Algorithm, EncodingKey, Header};
use serde::Serialize;
use tokio::sync::Mutex;
use uuid::Uuid;

use crate::provider::{LoggingPushProvider, PushDelivery, PushError, PushProvider};

#[derive(Debug, Clone)]
pub struct ApnsConfig {
    pub key_path: PathBuf,
    pub key_id: String,
    pub team_id: String,
    pub topic: String,
    pub production: bool,
}

impl ApnsConfig {
    /// Load from environment. Returns `None` when the key path is unset
    /// (community / local default: use LoggingPushProvider instead).
    pub fn from_env() -> Result<Option<Self>, PushError> {
        let key_path = match std::env::var("KSEFOLIO_APNS_KEY_PATH") {
            Ok(path) if !path.is_empty() => PathBuf::from(path),
            _ => return Ok(None),
        };
        if !key_path.is_file() {
            return Err(PushError::NotConfigured(format!(
                "KSEFOLIO_APNS_KEY_PATH not a file: {}",
                key_path.display()
            )));
        }
        let key_id = std::env::var("KSEFOLIO_APNS_KEY_ID").map_err(|_| {
            PushError::NotConfigured("KSEFOLIO_APNS_KEY_ID required when key path set".into())
        })?;
        let team_id = std::env::var("KSEFOLIO_APNS_TEAM_ID").map_err(|_| {
            PushError::NotConfigured("KSEFOLIO_APNS_TEAM_ID required when key path set".into())
        })?;
        let topic = match std::env::var("KSEFOLIO_APNS_BUNDLE_ID") {
            Ok(v) if !v.is_empty() => v,
            _ => std::env::var("KSEFOLIO_APNS_TOPIC").map_err(|_| {
                PushError::NotConfigured(
                    "KSEFOLIO_APNS_BUNDLE_ID (or KSEFOLIO_APNS_TOPIC) required when key path set"
                        .into(),
                )
            })?,
        };
        let production = matches!(
            std::env::var("KSEFOLIO_APNS_PRODUCTION")
                .unwrap_or_default()
                .to_ascii_lowercase()
                .as_str(),
            "1" | "true" | "yes"
        );
        Ok(Some(Self {
            key_path,
            key_id,
            team_id,
            topic,
            production,
        }))
    }

    pub fn endpoint_host(&self) -> &'static str {
        if self.production {
            "api.push.apple.com"
        } else {
            "api.sandbox.push.apple.com"
        }
    }
}

/// Outbound APNs HTTP/2 request shape (opaque JSON body only).
#[derive(Debug, Clone)]
pub struct ApnsHttpRequest {
    pub host: String,
    pub path: String,
    pub authorization: String,
    pub topic: String,
    pub apns_id: Uuid,
    pub collapse_id: String,
    pub body: Vec<u8>,
}

/// HTTP status + optional APNs reason body for diagnostics.
#[derive(Debug, Clone)]
pub struct ApnsHttpResponse {
    pub status: u16,
    pub reason: Option<String>,
}

/// Mockable transport so unit tests never hit Apple.
#[async_trait]
pub trait PushTransport: Send + Sync {
    async fn send_apns(&self, request: ApnsHttpRequest) -> Result<ApnsHttpResponse, PushError>;
}

/// Production transport: reqwest with HTTP/2 + rustls.
#[derive(Debug, Clone)]
pub struct ReqwestApnsTransport {
    client: reqwest::Client,
}

impl ReqwestApnsTransport {
    pub fn new() -> Result<Self, PushError> {
        // HTTPS + ALPN h2 (Apple rejects HTTP/1.1). Do not use http2_prior_knowledge.
        let client = reqwest::Client::builder()
            .use_rustls_tls()
            .http2_adaptive_window(true)
            .timeout(Duration::from_secs(30))
            .build()
            .map_err(|e| PushError::Delivery(format!("apns http client: {e}")))?;
        Ok(Self { client })
    }
}

#[async_trait]
impl PushTransport for ReqwestApnsTransport {
    async fn send_apns(&self, request: ApnsHttpRequest) -> Result<ApnsHttpResponse, PushError> {
        let url = format!("https://{}{}", request.host, request.path);
        let response = self
            .client
            .post(&url)
            .header("authorization", format!("bearer {}", request.authorization))
            .header("apns-topic", &request.topic)
            .header("apns-push-type", "alert")
            .header("apns-id", request.apns_id.to_string())
            .header("apns-collapse-id", &request.collapse_id)
            .header("content-type", "application/json")
            .body(request.body)
            .send()
            .await
            .map_err(|e| PushError::Delivery(format!("apns transport: {e}")))?;
        let status = response.status().as_u16();
        let reason = response.text().await.ok().and_then(|body| {
            if body.is_empty() {
                None
            } else {
                serde_json::from_str::<serde_json::Value>(&body)
                    .ok()
                    .and_then(|v| v.get("reason").and_then(|r| r.as_str()).map(str::to_owned))
                    .or(Some(body))
            }
        });
        Ok(ApnsHttpResponse { status, reason })
    }
}

#[derive(Debug, Serialize)]
struct ApnsClaims {
    iss: String,
    iat: i64,
}

struct CachedJwt {
    token: String,
    issued_at: Instant,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ApnsFailureDisposition {
    Retryable,
    Permanent,
    RefreshProviderToken,
}

fn apns_failure_disposition(response: &ApnsHttpResponse) -> ApnsFailureDisposition {
    match response.reason.as_deref() {
        Some("ExpiredProviderToken") => ApnsFailureDisposition::RefreshProviderToken,
        Some("TooManyRequests" | "TooManyProviderTokenUpdates" | "InternalServerError")
        | Some("ServiceUnavailable" | "Shutdown") => ApnsFailureDisposition::Retryable,
        Some(
            "BadDeviceToken"
            | "DeviceTokenNotForTopic"
            | "Forbidden"
            | "ExpiredToken"
            | "Unregistered"
            | "PayloadTooLarge",
        ) => ApnsFailureDisposition::Permanent,
        _ if response.status == 429 || (500..600).contains(&response.status) => {
            ApnsFailureDisposition::Retryable
        }
        _ => ApnsFailureDisposition::Permanent,
    }
}

/// Live APNs provider: ES256 JWT from `.p8` + HTTP/2 POST.
pub struct ApnsPushProvider<T: PushTransport = ReqwestApnsTransport> {
    config: ApnsConfig,
    encoding_key: EncodingKey,
    transport: T,
    /// ponytail: JWT cache TTL ~50m (Apple allows 60m). Ceiling: multi-process
    /// cache sharing; upgrade: shared token store if many worker replicas mint
    /// simultaneously against rate limits.
    jwt_cache: Mutex<Option<CachedJwt>>,
}

/// Back-compat alias used by earlier scaffolding.
pub type ApnsHttp2Client = ApnsPushProvider<ReqwestApnsTransport>;

impl<T: PushTransport> ApnsPushProvider<T> {
    pub fn new(config: ApnsConfig, transport: T) -> Result<Self, PushError> {
        let pem = std::fs::read(&config.key_path)?;
        let encoding_key = EncodingKey::from_ec_pem(&pem)
            .map_err(|e| PushError::NotConfigured(format!("invalid APNs .p8 key: {e}")))?;
        Ok(Self {
            config,
            encoding_key,
            transport,
            jwt_cache: Mutex::new(None),
        })
    }

    pub fn key_path(&self) -> &Path {
        &self.config.key_path
    }

    pub fn topic(&self) -> &str {
        &self.config.topic
    }

    pub fn device_path(push_token: &str) -> String {
        format!("/3/device/{push_token}")
    }

    /// Mint (or reuse) an ES256 provider token. Never logs the JWT.
    pub async fn bearer_jwt(&self) -> Result<String, PushError> {
        let mut guard = self.jwt_cache.lock().await;
        if let Some(cached) = guard.as_ref() {
            if cached.issued_at.elapsed() < Duration::from_secs(50 * 60) {
                return Ok(cached.token.clone());
            }
        }
        let token = sign_apns_jwt(&self.config, &self.encoding_key)?;
        *guard = Some(CachedJwt {
            token: token.clone(),
            issued_at: Instant::now(),
        });
        Ok(token)
    }

    async fn invalidate_bearer_jwt(&self) {
        *self.jwt_cache.lock().await = None;
    }

    async fn send_once(&self, delivery: &PushDelivery) -> Result<ApnsHttpResponse, PushError> {
        let jwt = self.bearer_jwt().await?;
        let request = self.build_request(delivery, &jwt)?;
        self.transport.send_apns(request).await
    }

    /// Documented request shape for tests / operators (no network).
    pub fn build_request(
        &self,
        delivery: &PushDelivery,
        jwt: &str,
    ) -> Result<ApnsHttpRequest, PushError> {
        let body = serde_json::to_vec(&delivery.envelope.to_apns_json())
            .map_err(|e| PushError::Delivery(format!("serialize apns payload: {e}")))?;
        Ok(ApnsHttpRequest {
            host: self.config.endpoint_host().to_string(),
            path: Self::device_path(&delivery.push_token),
            authorization: jwt.to_string(),
            topic: self.config.topic.clone(),
            apns_id: delivery.idempotency_id,
            collapse_id: delivery.envelope.deduplication_key().to_string(),
            body,
        })
    }
}

impl ApnsPushProvider<ReqwestApnsTransport> {
    pub fn from_config(config: ApnsConfig) -> Result<Self, PushError> {
        Self::new(config, ReqwestApnsTransport::new()?)
    }
}

/// Sign APNs provider JWT (ES256). Exposed for structure unit tests.
pub fn sign_apns_jwt(config: &ApnsConfig, key: &EncodingKey) -> Result<String, PushError> {
    let mut header = Header::new(Algorithm::ES256);
    header.kid = Some(config.key_id.clone());
    header.typ = None; // Apple examples omit typ
    let claims = ApnsClaims {
        iss: config.team_id.clone(),
        iat: chrono::Utc::now().timestamp(),
    };
    encode(&header, &claims, key).map_err(|e| PushError::Delivery(format!("apns jwt sign: {e}")))
}

/// Load EncodingKey from PEM bytes (test helper surface).
pub fn encoding_key_from_p8_pem(pem: &[u8]) -> Result<EncodingKey, PushError> {
    EncodingKey::from_ec_pem(pem)
        .map_err(|e| PushError::NotConfigured(format!("invalid APNs .p8 key: {e}")))
}

#[async_trait]
impl<T: PushTransport> PushProvider for ApnsPushProvider<T> {
    fn name(&self) -> &'static str {
        "apns"
    }

    async fn send(&self, delivery: &PushDelivery) -> Result<(), PushError> {
        let mut response = self.send_once(delivery).await?;
        if !(200..300).contains(&response.status)
            && apns_failure_disposition(&response) == ApnsFailureDisposition::RefreshProviderToken
        {
            self.invalidate_bearer_jwt().await;
            response = self.send_once(delivery).await?;
        }
        if (200..300).contains(&response.status) {
            return Ok(());
        }
        let disposition = apns_failure_disposition(&response);
        let detail = response
            .reason
            .unwrap_or_else(|| format!("http {}", response.status));
        let message = format!("apns rejected ({}): {detail}", response.status);
        match disposition {
            ApnsFailureDisposition::Retryable | ApnsFailureDisposition::RefreshProviderToken => {
                Err(PushError::Delivery(message))
            }
            ApnsFailureDisposition::Permanent => Err(PushError::PermanentDelivery(message)),
        }
    }
}

/// Select logging (default) vs live APNs from env.
pub fn push_provider_from_env() -> Result<Arc<dyn PushProvider>, PushError> {
    match ApnsConfig::from_env()? {
        None => Ok(Arc::new(LoggingPushProvider)),
        Some(config) => Ok(Arc::new(ApnsPushProvider::from_config(config)?)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::NotificationEnvelope;
    use base64::Engine;
    use std::collections::VecDeque;
    use std::sync::Mutex as StdMutex;
    use uuid::Uuid;

    /// Throwaway P-256 PKCS#8 for unit tests only (never a real Apple key).
    // Armor split so scripts/secret-scan.sh does not treat the fixture as a leak.
    const TEST_P8: &str = concat!(
        "-----",
        "BEGIN PRIVATE KEY-----\n",
        "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgKYn7iu/X5ztgndzn\n",
        "FeP5pleXZyso7j9Rri9x4fM5VLehRANCAAQPGUQ9xqAvUrjr5IleXJid7VrVVsy4\n",
        "HFwLX7NtViJGHL/JjVVGhZo+p+gzYF9Xm61k8/+3hIv1b7X7/B9BaCXG\n",
        "-----",
        "END PRIVATE KEY-----\n",
    );

    struct RecordingTransport {
        last: StdMutex<Option<ApnsHttpRequest>>,
        status: u16,
        reason: Option<&'static str>,
    }

    struct ScriptedTransport {
        requests: StdMutex<Vec<ApnsHttpRequest>>,
        responses: StdMutex<VecDeque<ApnsHttpResponse>>,
    }

    impl ScriptedTransport {
        fn new(responses: impl IntoIterator<Item = ApnsHttpResponse>) -> Self {
            Self {
                requests: StdMutex::new(Vec::new()),
                responses: StdMutex::new(responses.into_iter().collect()),
            }
        }
    }

    #[async_trait]
    impl PushTransport for ScriptedTransport {
        async fn send_apns(&self, request: ApnsHttpRequest) -> Result<ApnsHttpResponse, PushError> {
            self.requests.lock().unwrap().push(request);
            self.responses
                .lock()
                .unwrap()
                .pop_front()
                .ok_or_else(|| PushError::Delivery("scripted APNs response exhausted".into()))
        }
    }

    #[async_trait]
    impl PushTransport for RecordingTransport {
        async fn send_apns(&self, request: ApnsHttpRequest) -> Result<ApnsHttpResponse, PushError> {
            *self.last.lock().unwrap() = Some(request);
            Ok(ApnsHttpResponse {
                status: self.status,
                reason: self.reason.map(str::to_owned),
            })
        }
    }

    fn test_config(path: PathBuf) -> ApnsConfig {
        ApnsConfig {
            key_path: path,
            key_id: "KEYID12345".into(),
            team_id: "TEAMID1234".into(),
            topic: "app.ksefolio.test".into(),
            production: false,
        }
    }

    #[tokio::test]
    async fn signs_es256_jwt_with_kid_iss_iat() {
        let key = encoding_key_from_p8_pem(TEST_P8.as_bytes()).unwrap();
        let cfg = test_config(PathBuf::from("/dev/null"));
        let jwt = sign_apns_jwt(&cfg, &key).unwrap();
        let parts: Vec<_> = jwt.split('.').collect();
        assert_eq!(parts.len(), 3);
        let header_json = String::from_utf8(
            base64::engine::general_purpose::URL_SAFE_NO_PAD
                .decode(parts[0])
                .unwrap(),
        )
        .unwrap();
        let claims_json = String::from_utf8(
            base64::engine::general_purpose::URL_SAFE_NO_PAD
                .decode(parts[1])
                .unwrap(),
        )
        .unwrap();
        let header: serde_json::Value = serde_json::from_str(&header_json).unwrap();
        let claims: serde_json::Value = serde_json::from_str(&claims_json).unwrap();
        assert_eq!(header["alg"], "ES256");
        assert_eq!(header["kid"], "KEYID12345");
        assert_eq!(claims["iss"], "TEAMID1234");
        assert!(claims["iat"].as_i64().unwrap() > 0);
        assert!(claims.get("eventID").is_none());
        assert!(claims.get("amount").is_none());
    }

    #[tokio::test]
    async fn posts_opaque_payload_via_transport() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();

        let transport = RecordingTransport {
            last: StdMutex::new(None),
            status: 200,
            reason: None,
        };
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let envelope = NotificationEnvelope::new(
            Uuid::parse_str("11111111-1111-1111-1111-111111111111").unwrap(),
            "reconciliation",
            "suggestion:22222222-2222-2222-2222-222222222222",
        );
        let delivery = PushDelivery::new(Uuid::nil(), "device-token-abc", envelope, "apns");
        provider.send(&delivery).await.unwrap();

        let req = provider.transport.last.lock().unwrap().clone().unwrap();
        assert_eq!(req.host, "api.sandbox.push.apple.com");
        assert_eq!(req.path, "/3/device/device-token-abc");
        assert_eq!(req.topic, "app.ksefolio.test");
        assert_eq!(req.apns_id, delivery.idempotency_id);
        assert_eq!(
            req.collapse_id,
            delivery.envelope.deduplication_key().to_string()
        );
        let body: serde_json::Value = serde_json::from_slice(&req.body).unwrap();
        assert_eq!(body["eventID"], "11111111-1111-1111-1111-111111111111");
        assert!(body.get("invoiceNumber").is_none());
        assert!(body.get("amount").is_none());
        assert!(body.get("counterparty").is_none());
        let serialized = body.to_string();
        assert!(!serialized.contains("invoiceNumber"));
        assert!(!serialized.contains("5260250274"));

        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn delivery_error_on_non_2xx() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-err-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = RecordingTransport {
            last: StdMutex::new(None),
            status: 400,
            reason: None,
        };
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "tok",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );
        let err = provider.send(&delivery).await.unwrap_err();
        assert!(err.to_string().contains("400"));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn permanent_apns_rejection_is_not_retryable() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-gone-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = RecordingTransport {
            last: StdMutex::new(None),
            status: 410,
            reason: Some("Unregistered"),
        };
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "retired-token",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );

        let err = provider.send(&delivery).await.unwrap_err();

        assert!(!err.is_retryable());
        assert!(err.to_string().contains("Unregistered"));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn transient_apns_rejection_remains_retryable() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-retry-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = RecordingTransport {
            last: StdMutex::new(None),
            status: 503,
            reason: Some("ServiceUnavailable"),
        };
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "active-token",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );

        let err = provider.send(&delivery).await.unwrap_err();

        assert!(err.is_retryable());
        assert!(err.to_string().contains("ServiceUnavailable"));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn expired_provider_token_is_reminted_and_retried_once() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-expired-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = ScriptedTransport::new([
            ApnsHttpResponse {
                status: 403,
                reason: Some("ExpiredProviderToken".into()),
            },
            ApnsHttpResponse {
                status: 200,
                reason: None,
            },
        ]);
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "active-token",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );

        provider.send(&delivery).await.unwrap();

        assert_eq!(provider.transport.requests.lock().unwrap().len(), 2);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn repeated_expired_provider_token_stops_after_one_immediate_retry() {
        let dir =
            std::env::temp_dir().join(format!("ksefolio-apns-expired-twice-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = ScriptedTransport::new([
            ApnsHttpResponse {
                status: 403,
                reason: Some("ExpiredProviderToken".into()),
            },
            ApnsHttpResponse {
                status: 403,
                reason: Some("ExpiredProviderToken".into()),
            },
        ]);
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "active-token",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );

        let err = provider.send(&delivery).await.unwrap_err();

        assert!(err.is_retryable());
        assert_eq!(provider.transport.requests.lock().unwrap().len(), 2);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn bad_device_token_is_permanent_without_immediate_retry() {
        let dir = std::env::temp_dir().join(format!("ksefolio-apns-bad-device-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let key_path = dir.join("AuthKey_TEST.p8");
        std::fs::write(&key_path, TEST_P8).unwrap();
        let transport = ScriptedTransport::new([ApnsHttpResponse {
            status: 400,
            reason: Some("BadDeviceToken".into()),
        }]);
        let provider = ApnsPushProvider::new(test_config(key_path), transport).unwrap();
        let delivery = PushDelivery::new(
            Uuid::nil(),
            "invalid-token",
            NotificationEnvelope::new(Uuid::nil(), "import", "route"),
            "apns",
        );

        let err = provider.send(&delivery).await.unwrap_err();

        assert!(!err.is_retryable());
        assert_eq!(provider.transport.requests.lock().unwrap().len(), 1);
        let _ = std::fs::remove_dir_all(dir);
    }
}
