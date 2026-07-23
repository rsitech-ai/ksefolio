import Foundation

/// Closed display labels for known KSeF connection `status` wire values (Settings connections UI).
///
/// Unknown statuses stay raw (server free-form / extension) — do not invent labels.
public enum ConnectionStatusLabel: Sendable {
    /// Human label for Settings connection status·until line. Known statuses localize; others passthrough.
    public static func display(_ status: String) -> String {
        switch status {
        case "active":
            String(localized: "Active", comment: "KSeF connection status; PL: Aktywna")
        case "rotated":
            String(localized: "Rotated", comment: "KSeF connection status; PL: Rotowany")
        case "revoked":
            String(localized: "Revoked", comment: "KSeF connection status; PL: Unieważniony")
        default:
            // ponytail: unknown/extension connection statuses stay wire-raw; add a case when the server gains a closed status.
            status
        }
    }
}
