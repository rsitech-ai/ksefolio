//! Push provider trait and community logging implementation.

use async_trait::async_trait;
use sha2::{Digest, Sha256};
use thiserror::Error;
use uuid::Uuid;

use crate::NotificationEnvelope;

#[derive(Debug, Error)]
pub enum PushError {
    #[error("provider not configured: {0}")]
    NotConfigured(String),
    #[error("delivery failed: {0}")]
    Delivery(String),
    #[error("permanent delivery failure: {0}")]
    PermanentDelivery(String),
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
}

impl PushError {
    /// Whether retrying the same event/device/provider tuple can reasonably
    /// succeed without changing the request or provider configuration.
    pub fn is_retryable(&self) -> bool {
        matches!(self, Self::Delivery(_) | Self::Io(_))
    }
}

/// One device delivery attempt.
#[derive(Debug, Clone)]
pub struct PushDelivery {
    pub device_session_id: Uuid,
    /// Device push token. Providers must never log the full token.
    pub push_token: String,
    pub envelope: NotificationEnvelope,
    /// Stable event/device/provider correlation ID sent as APNs `apns-id`.
    ///
    /// This aids tracing across retries; it does not make APNs delivery
    /// exactly-once. Receivers deduplicate by `envelope.event_id`.
    pub idempotency_id: Uuid,
}

impl PushDelivery {
    pub fn new(
        device_session_id: Uuid,
        push_token: impl Into<String>,
        envelope: NotificationEnvelope,
        provider: &str,
    ) -> Self {
        let mut hasher = Sha256::new();
        hasher.update(b"ksefolio.notification.delivery.v1\0");
        hasher.update(envelope.event_id.as_bytes());
        hasher.update(device_session_id.as_bytes());
        hasher.update(provider.as_bytes());
        let digest = hasher.finalize();
        let mut id_bytes = [0_u8; 16];
        id_bytes.copy_from_slice(&digest[..16]);
        // RFC 9562 UUIDv8: application-defined payload with RFC variant bits.
        id_bytes[6] = (id_bytes[6] & 0x0f) | 0x80;
        id_bytes[8] = (id_bytes[8] & 0x3f) | 0x80;
        Self {
            device_session_id,
            push_token: push_token.into(),
            envelope,
            idempotency_id: Uuid::from_bytes(id_bytes),
        }
    }
}

#[async_trait]
pub trait PushProvider: Send + Sync {
    fn name(&self) -> &'static str;
    async fn send(&self, delivery: &PushDelivery) -> Result<(), PushError>;
}

/// Community default: log opaque event IDs only (token redacted).
#[derive(Debug, Default, Clone)]
pub struct LoggingPushProvider;

#[async_trait]
impl PushProvider for LoggingPushProvider {
    fn name(&self) -> &'static str {
        "logging"
    }

    async fn send(&self, delivery: &PushDelivery) -> Result<(), PushError> {
        let token_hint = redact_token(&delivery.push_token);
        tracing::info!(
            provider = self.name(),
            event_id = %delivery.envelope.event_id,
            category = %delivery.envelope.category,
            device_session_id = %delivery.device_session_id,
            push_token = %token_hint,
            "notification delivery (logging provider)"
        );
        Ok(())
    }
}

fn redact_token(token: &str) -> String {
    if token.len() <= 8 {
        return "****".into();
    }
    format!("{}…{}", &token[..4], &token[token.len() - 4..])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redacts_middle_of_token() {
        assert_eq!(redact_token("abcdefghijklmnop"), "abcd…mnop");
        assert_eq!(redact_token("short"), "****");
    }

    #[test]
    fn delivery_id_is_stable_per_event_device_provider() {
        let event_id = Uuid::parse_str("11111111-1111-1111-1111-111111111111").unwrap();
        let device_a = Uuid::parse_str("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa").unwrap();
        let device_b = Uuid::parse_str("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb").unwrap();
        let envelope = NotificationEnvelope::new(event_id, "import", "route");

        let first = PushDelivery::new(device_a, "token-a", envelope.clone(), "apns");
        let duplicate = PushDelivery::new(device_a, "token-a", envelope.clone(), "apns");
        let other_device = PushDelivery::new(device_b, "token-b", envelope, "apns");

        assert_eq!(first.idempotency_id, duplicate.idempotency_id);
        assert_ne!(first.idempotency_id, other_device.idempotency_id);
    }
}
