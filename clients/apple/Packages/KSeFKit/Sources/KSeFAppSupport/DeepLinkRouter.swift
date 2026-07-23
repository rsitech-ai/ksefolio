import Foundation
import KSeFDomain

/// Parses `ksef://` URLs into `AppCommand` values for the shell command layer.
/// Never mutates settlement state — navigation / refresh only.
/// Org id in the path is a navigation hint only; callers must membership-check
/// before `selectOrganization` — never trust it for auth.
public enum DeepLinkRouter: Sendable {
    /// Organization id segment when the URL is a valid `ksef://organization/…` link.
    public static func organizationID(from url: URL) -> OrganizationID? {
        guard url.scheme == WidgetDeepLink.scheme else { return nil }
        guard (url.host ?? "") == "organization" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard let raw = parts.first, !raw.isEmpty else { return nil }
        return OrganizationID(rawValue: raw)
    }

    /// Fail-closed membership gate: URL org must appear in session memberships.
    public static func isMember(
        _ organizationID: OrganizationID,
        of memberOrganizationIDs: some Collection<String>
    ) -> Bool {
        memberOrganizationIDs.contains(organizationID.rawValue)
    }

    /// Map a deep link to a command. Unknown paths return nil (fail closed).
    public static func command(from url: URL) -> AppCommand? {
        guard url.scheme == WidgetDeepLink.scheme else { return nil }
        // ksef://organization/{id}/overview
        // ksef://organization/{id}/invoice/{invoiceID}
        // ksef://organization/{id}/reconciliation[/{suggestionID}]
        // ksef://organization/{id}/banking/{bankTransactionID}
        // ksef://organization/{id}/operations/sync
        // ksef://organization/{id}/notification/{eventID}
        let host = url.host ?? ""
        guard host == "organization" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        // parts: [orgID, …]
        guard parts.count >= 2 else { return nil }
        let rest = Array(parts.dropFirst())
        guard let head = rest.first else { return nil }

        switch head {
        case "overview":
            return .openOverview
        case "invoice":
            guard rest.count >= 2, !rest[1].isEmpty else { return nil }
            return .openInvoice(InvoiceID(rawValue: rest[1]))
        case "reconciliation":
            if rest.count >= 2, !rest[1].isEmpty {
                return .openReconciliationSuggestion(SuggestionID(rawValue: rest[1]))
            }
            return .openReconciliationInbox
        case "banking":
            guard rest.count >= 2, !rest[1].isEmpty else { return nil }
            return .openBankTransaction(BankTransactionID(rawValue: rest[1]))
        case "operations":
            guard rest.count >= 2, rest[1] == "sync" else { return nil }
            return .openSyncHealth
        case "notification":
            guard rest.count >= 2, !rest[1].isEmpty else { return nil }
            return .openNotification(eventID: rest[1])
        default:
            return nil
        }
    }
}
