import Foundation

/// Closed display labels for known audit `resourceType` wire values (Operations UI).
///
/// Unknown types stay raw (server free-form / extension) — do not invent labels.
public enum AuditResourceTypeLabel: Sendable {
    /// Human label for Operations audit rows. Known types localize; others passthrough.
    public static func display(_ resourceType: String) -> String {
        switch resourceType {
        case "invoice":
            String(localized: "Invoice", comment: "Audit resource type; PL: Faktura")
        case "settlement":
            String(localized: "Settlement", comment: "Audit resource type; PL: Rozliczenie")
        case "bankTransaction":
            String(localized: "Bank transaction", comment: "Audit resource type; PL: Transakcja bankowa")
        case "bankImport":
            String(localized: "Bank import", comment: "Audit resource type; PL: Import bankowy")
        case "suggestion":
            String(localized: "Suggestion", comment: "Audit resource type; PL: Sugestia")
        case "job":
            String(localized: "Job", comment: "Audit resource type; PL: Zadanie")
        case "clientPolicy":
            String(localized: "Client policy", comment: "Audit resource type; PL: Polityka klienta")
        case "organization_member":
            String(localized: "Organization member", comment: "Audit resource type; PL: Członek organizacji")
        case "ksef_credential":
            String(localized: "KSeF credential", comment: "Audit resource type; PL: Poświadczenie KSeF")
        case "dataExport":
            String(localized: "Data export", comment: "Audit resource type; PL: Eksport danych")
        case "deletionRequest":
            String(localized: "Deletion request", comment: "Audit resource type; PL: Żądanie usunięcia")
        case "syncRun":
            String(localized: "Sync run", comment: "Audit resource type; PL: Przebieg synchronizacji")
        case "deviceSession":
            String(localized: "Device session", comment: "Audit resource type; PL: Sesja urządzenia")
        default:
            // ponytail: unknown/extension resource types stay wire-raw; add a case when the server gains a closed type.
            resourceType
        }
    }
}
