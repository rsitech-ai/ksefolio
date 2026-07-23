import Foundation

/// Closed display labels for known audit `action` wire values (Operations UI).
///
/// Unknown actions stay raw (server free-form / extension) — do not invent labels.
public enum AuditActionLabel: Sendable {
    /// Human label for Operations audit rows. Known actions localize; others passthrough.
    public static func display(_ action: String) -> String {
        switch action {
        case "settlement.confirm", "reconciliation.confirm":
            String(localized: "Settlement confirmed", comment: "Audit action; PL: Potwierdzono rozliczenie")
        case "settlement.reject", "reconciliation.reject":
            String(localized: "Settlement rejected", comment: "Audit action; PL: Odrzucono rozliczenie")
        case "settlement.manual":
            String(
                localized: "Manual settlement recorded",
                comment: "Audit action; PL: Zarejestrowano rozliczenie ręczne"
            )
        case "settlement.allocate":
            String(localized: "Settlement allocated", comment: "Audit action; PL: Alokowano rozliczenie")
        case "settlement.reverse":
            String(localized: "Settlement reversed", comment: "Audit action; PL: Cofnięto rozliczenie")
        case "bank_import.create":
            String(localized: "Import created", comment: "Audit action; PL: Utworzono import")
        case "bank_import.reverse", "import.reverse":
            String(localized: "Import reversed", comment: "Audit action; PL: Cofnięto import")
        case "bank_transaction.classify":
            String(
                localized: "Bank transaction classified",
                comment: "Audit action; PL: Sklasyfikowano transakcję bankową"
            )
        case "device.revoke":
            String(localized: "Device revoked", comment: "Audit action; PL: Unieważniono urządzenie")
        case "policy.update":
            String(localized: "Policy updated", comment: "Audit action; PL: Zaktualizowano politykę")
        case "job.requeue":
            String(localized: "Job requeued", comment: "Audit action; PL: Ponowiono zadanie")
        case "sync.enqueue":
            String(localized: "Sync enqueued", comment: "Audit action; PL: Dodano synchronizację do kolejki")
        case "invoice.export_raw":
            String(localized: "Raw invoice exported", comment: "Audit action; PL: Wyeksportowano surowy XML faktury")
        case "organization.member.role_change":
            String(localized: "Member role changed", comment: "Audit action; PL: Zmieniono rolę członka")
        case "organization.export.request":
            String(
                localized: "Organization export requested",
                comment: "Audit action; PL: Zażądano eksportu organizacji"
            )
        case "organization.export.complete":
            String(
                localized: "Organization export completed",
                comment: "Audit action; PL: Ukończono eksport organizacji"
            )
        case "user.deletion_request":
            String(localized: "Deletion requested", comment: "Audit action; PL: Zażądano usunięcia konta")
        default:
            // ponytail: unknown/extension actions stay wire-raw; add a case when the server gains a closed action.
            action
        }
    }
}
