import Foundation

/// Closed display labels for known bank-import `formatId` wire values (Banking import UI).
///
/// Unknown formats stay raw (server free-form / extension) — do not invent labels.
public enum BankImportFormatLabel: Sendable {
    /// Human label for Bank Import last-import Format row. Known formats localize; others passthrough.
    public static func display(_ formatId: String) -> String {
        switch formatId {
        case "camt.053":
            String(localized: "CAMT.053", comment: "Bank import format; PL: CAMT.053")
        case "mt940":
            String(localized: "MT940", comment: "Bank import format; PL: MT940")
        case "csv":
            String(localized: "CSV", comment: "Bank import format; PL: CSV")
        default:
            // ponytail: unknown/extension bank-import formats stay wire-raw; add a case when the server gains a closed format.
            formatId
        }
    }
}
