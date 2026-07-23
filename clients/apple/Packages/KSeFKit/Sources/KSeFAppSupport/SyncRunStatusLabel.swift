import Foundation

/// Closed display labels for known sync-run `status` / `skipReason` wire values (Operations UI).
///
/// Unknown statuses and skip reasons stay raw (server free-form / extension) — do not invent labels.
public enum SyncRunStatusLabel: Sendable {
    /// Human label for Operations sync-run status. Known statuses localize; others passthrough.
    public static func display(_ status: String) -> String {
        switch status {
        case "queued":
            String(localized: "Queued", comment: "Sync run status; PL: W kolejce")
        case "running":
            String(localized: "Running", comment: "Sync run status; PL: W toku")
        case "completed":
            String(localized: "Completed", comment: "Sync run status; PL: Ukończono")
        case "failed":
            String(localized: "Failed", comment: "Sync run status; PL: Niepowodzenie")
        case "skipped":
            String(localized: "Skipped", comment: "Sync run status; PL: Pominięto")
        default:
            // ponytail: unknown/extension sync-run statuses stay wire-raw; add a case when the server gains a closed status.
            status
        }
    }

    /// Human label for Operations sync-run skip reason. Known reasons localize; others passthrough.
    public static func skipReason(_ reason: String) -> String {
        switch reason {
        case "no_credentials":
            String(
                localized: "No KSeF credentials (dry-run)",
                comment: "Sync skip reason; PL: Brak poświadczeń KSeF (próbny przebieg)"
            )
        default:
            // ponytail: unknown/extension skip reasons stay wire-raw; add a case when the server gains a closed reason.
            reason
        }
    }
}
