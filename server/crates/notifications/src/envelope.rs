//! Opaque APNs / push envelope (design §9.6).

use serde_json::{json, Value};
use uuid::Uuid;

/// Privacy-minimized notification envelope for APNs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NotificationEnvelope {
    pub event_id: Uuid,
    pub category: String,
    pub route_token: String,
}

impl NotificationEnvelope {
    pub fn new(
        event_id: Uuid,
        category: impl Into<String>,
        route_token: impl Into<String>,
    ) -> Self {
        Self {
            event_id,
            category: category.into(),
            route_token: route_token.into(),
        }
    }

    /// Stable receiving-side key for at-least-once push delivery.
    ///
    /// A client should persist processed event IDs and avoid repeating route or
    /// detail-fetch side effects when APNs delivers the same event again.
    pub fn deduplication_key(&self) -> Uuid {
        self.event_id
    }

    /// APNs JSON with opaque identifiers and generic localized text only.
    pub fn to_apns_json(&self) -> Value {
        json!({
            "aps": {
                "alert": {
                    "title-loc-key": "NOTIFICATION_GENERIC_TITLE",
                    "loc-key": "NOTIFICATION_GENERIC_BODY",
                },
                "sound": "default",
                "mutable-content": 0,
            },
            "eventID": self.event_id.to_string(),
            "category": self.category,
            "routeToken": self.route_token,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn event_id_is_the_receiving_side_deduplication_key() {
        let event_id = Uuid::parse_str("11111111-1111-1111-1111-111111111111").unwrap();
        let original = NotificationEnvelope::new(event_id, "import", "route-a");
        let retried_with_changed_routing =
            NotificationEnvelope::new(event_id, "reconciliation", "route-b");

        assert_eq!(original.deduplication_key(), event_id);
        assert_eq!(
            original.deduplication_key(),
            retried_with_changed_routing.deduplication_key()
        );
    }
}
