//! Privacy-minimized push notifications (APNs foundation).
//!
//! Push envelopes carry opaque event IDs only — never invoice numbers,
//! counterparties, or amounts. Community builds use `LoggingPushProvider`;
//! production selects `ApnsPushProvider` when `KSEFOLIO_APNS_KEY_PATH` is set
//! (never commit the `.p8` key).
//!
//! Delivery is at-least-once: a provider success can occur before its database
//! receipt is durable. `apns-id` is a correlation identifier, not an
//! exactly-once guarantee. APNs retries use the event UUID as
//! `apns-collapse-id`, and receivers must deduplicate routing/detail fetches by
//! the opaque `eventID` carried in every envelope.

#![forbid(unsafe_code)]

mod apns;
mod envelope;
mod provider;

pub use apns::{
    encoding_key_from_p8_pem, push_provider_from_env, sign_apns_jwt, ApnsConfig, ApnsHttp2Client,
    ApnsHttpRequest, ApnsHttpResponse, ApnsPushProvider, PushTransport, ReqwestApnsTransport,
};
pub use envelope::NotificationEnvelope;
pub use provider::{LoggingPushProvider, PushDelivery, PushError, PushProvider};

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    #[test]
    fn push_payload_contains_no_invoice_or_counterparty_details() {
        let envelope = NotificationEnvelope::new(
            Uuid::parse_str("11111111-1111-1111-1111-111111111111").unwrap(),
            "reconciliation",
            "suggestion:22222222-2222-2222-2222-222222222222",
        );
        let serialized = envelope.to_apns_json().to_string();
        assert!(!serialized.contains("invoiceNumber"));
        assert!(!serialized.contains("counterparty"));
        assert!(!serialized.contains("amount"));
        assert!(serialized.contains("11111111-1111-1111-1111-111111111111"));
        assert!(serialized.contains("reconciliation"));
    }
}
