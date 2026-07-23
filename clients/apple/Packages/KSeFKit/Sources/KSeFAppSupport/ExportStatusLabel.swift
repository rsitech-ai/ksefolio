import Foundation

/// Closed display labels for known organization-export `status` wire values (Settings privacy UI).
///
/// Unknown statuses stay raw (server free-form / extension) — do not invent labels.
public enum ExportStatusLabel: Sendable {
    /// Human label for Settings export status line. Known statuses localize; others passthrough.
    public static func display(_ status: String) -> String {
        switch status {
        case "queued":
            String(localized: "Queued", comment: "Export status; PL: W kolejce")
        case "running":
            String(localized: "Running", comment: "Export status; PL: W toku")
        case "completed":
            String(localized: "Completed", comment: "Export status; PL: Ukończono")
        case "failed":
            String(localized: "Failed", comment: "Export status; PL: Błąd")
        default:
            // ponytail: unknown/extension export statuses stay wire-raw; add a case when the server gains a closed status.
            status
        }
    }
}
