import Foundation

/// Closed display labels for known dead-letter `job.kind` wire values (Operations UI).
///
/// Unknown kinds stay raw (server free-form) — do not invent labels.
public enum DeadLetterJobKindLabel: Sendable {
    /// Human label for Operations dead-letter rows. Known kinds localize; others passthrough.
    public static func display(_ kind: String) -> String {
        switch kind {
        case "reconcile_org":
            String(
                localized: "Organization reconcile",
                comment: "Dead-letter job kind; PL: Uzgodnienie organizacji"
            )
        case "bank_import.parse":
            String(
                localized: "Bank import parse",
                comment: "Dead-letter job kind; PL: Parsowanie importu bankowego"
            )
        case "ksef.sync":
            String(
                localized: "KSeF sync",
                comment: "Dead-letter job kind; PL: Synchronizacja KSeF"
            )
        case "org.export":
            String(
                localized: "Organization export",
                comment: "Dead-letter job kind; PL: Eksport organizacji"
            )
        default:
            // ponytail: unknown/extension kinds stay wire-raw; add a case when the server gains a closed kind.
            kind
        }
    }
}
