import AppIntents
import KSeFAppSupport

/// App-bundle registration for the intents implemented by KSeFAppSupport.
///
/// The provider intentionally lives in an app source target so Xcode includes
/// its phrase metadata in each platform bundle.
struct KSeFolioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: FindInvoicesIntent(),
            phrases: [
                "Find invoices in \(.applicationName)",
                "Search invoices in \(.applicationName)",
            ],
            shortTitle: "Find Invoices",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenReconciliationInboxIntent(),
            phrases: [
                "Open reconciliation in \(.applicationName)",
                "Show review inbox in \(.applicationName)",
            ],
            shortTitle: "Open Review",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: ShowOverdueSummaryIntent(),
            phrases: [
                "Show overdue in \(.applicationName)",
                "Overdue summary in \(.applicationName)",
            ],
            shortTitle: "Overdue Summary",
            systemImageName: "exclamationmark.circle"
        )
        AppShortcut(
            intent: RefreshOrganizationIntent(),
            phrases: [
                "Refresh \(.applicationName)",
                "Synchronize \(.applicationName)",
            ],
            shortTitle: "Refresh",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: OpenInvoiceIntent(),
            phrases: [
                "Open invoice in \(.applicationName)",
            ],
            shortTitle: "Open Invoice",
            systemImageName: "doc.text"
        )
    }
}
