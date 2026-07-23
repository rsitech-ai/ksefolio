//! Redaction + envelope privacy regression for APNs payloads.

use ksefolio_notifications::NotificationEnvelope;
use uuid::Uuid;

#[test]
fn push_payload_contains_no_invoice_or_counterparty_details() {
    let envelope = NotificationEnvelope::new(
        Uuid::parse_str("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee").unwrap(),
        "import",
        "import:ffffffff-1111-2222-3333-444444444444",
    );
    let json = envelope.to_apns_json();
    let serialized = json.to_string();
    assert_eq!(json["eventID"], "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee");
    assert_eq!(json["category"], "import");
    assert!(json.get("detail").is_none());
    assert!(json.get("invoiceNumber").is_none());
    assert!(!serialized.contains("invoiceNumber"));
    assert!(!serialized.contains("counterparty"));
    assert!(!serialized.contains("5260250274"));
}
