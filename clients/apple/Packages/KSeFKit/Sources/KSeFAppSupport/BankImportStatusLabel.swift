import Foundation

/// Closed display labels for known bank-import `status` wire values (Banking import UI).
///
/// Unknown statuses stay raw (server free-form / extension) — do not invent labels.
public enum BankImportStatusLabel: Sendable {
    /// Human label for Bank Import last-import Status row. Known statuses localize; others passthrough.
    public static func display(_ status: String) -> String {
        switch status {
        case "quarantined":
            String(localized: "Quarantined", comment: "Bank import status; PL: W kwarantannie")
        case "parsed":
            String(localized: "Parsed", comment: "Bank import status; PL: Sparsowany")
        case "committed":
            String(localized: "Committed", comment: "Bank import status; PL: Zatwierdzony")
        case "reversed":
            String(localized: "Reversed", comment: "Bank import status; PL: Cofnięty")
        case "failed":
            String(localized: "Failed", comment: "Bank import status; PL: Błąd")
        default:
            // ponytail: unknown/extension bank-import statuses stay wire-raw; add a case when the server gains a closed status.
            status
        }
    }
}
