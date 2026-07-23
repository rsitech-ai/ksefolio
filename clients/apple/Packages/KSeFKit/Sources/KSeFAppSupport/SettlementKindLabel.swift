import Foundation

/// Closed display labels for known settlement-event `kind` wire values (invoice detail UI).
///
/// Unknown kinds stay raw (server free-form / extension) — do not invent labels.
public enum SettlementKindLabel: Sendable {
    /// Human label for settlement kind chrome. Known kinds localize; others passthrough.
    public static func display(_ kind: String) -> String {
        switch kind {
        case "allocation":
            String(localized: "Allocation", comment: "Settlement event kind; PL: Alokacja")
        case "manual":
            String(localized: "Manual", comment: "Settlement event kind; PL: Ręczne")
        case "reversal":
            String(localized: "Reversal", comment: "Settlement event kind; PL: Cofnięcie")
        default:
            // ponytail: unknown/extension settlement kinds stay wire-raw; add a case when the server gains a closed kind.
            kind
        }
    }
}
