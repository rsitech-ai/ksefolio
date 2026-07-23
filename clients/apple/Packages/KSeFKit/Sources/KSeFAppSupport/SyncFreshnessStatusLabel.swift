import Foundation

/// Closed display labels for known sync-freshness `status` wire values (Overview / Operations).
///
/// Unknown statuses use the bounded `Unknown` label. Their raw values remain in
/// `SyncFreshnessDTO.status` for diagnostics, never user-facing copy.
public enum SyncFreshnessStatusLabel: Sendable {
    /// Human label when freshness falls through to `status`.
    public static func display(_ status: String) -> String {
        switch status {
        case "known":
            String(localized: "Known", comment: "Sync freshness status; PL: Znany")
        case "unknown":
            String(localized: "Unknown", comment: "Sync freshness status; PL: Nieznany")
        default:
            String(localized: "Unknown", comment: "Sync freshness status; PL: Nieznany")
        }
    }
}
