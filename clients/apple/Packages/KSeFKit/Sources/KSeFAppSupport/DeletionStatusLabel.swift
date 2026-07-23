import Foundation

/// Closed display labels for known account-deletion `status` wire values (Settings privacy UI).
///
/// Unknown statuses stay raw (server free-form / extension) — do not invent labels.
public enum DeletionStatusLabel: Sendable {
    /// Human label for Settings deletion status line. Known statuses localize; others passthrough.
    public static func display(_ status: String) -> String {
        switch status {
        case "recorded":
            String(localized: "Recorded", comment: "Deletion request status; PL: Zarejestrowano")
        case "operator_review":
            String(localized: "Operator review", comment: "Deletion request status; PL: Przegląd operatora")
        case "completed":
            String(localized: "Completed", comment: "Deletion request status; PL: Ukończono")
        case "rejected":
            String(localized: "Rejected", comment: "Deletion request status; PL: Odrzucono")
        default:
            // ponytail: unknown/extension deletion statuses stay wire-raw; add a case when the server gains a closed status.
            status
        }
    }
}
