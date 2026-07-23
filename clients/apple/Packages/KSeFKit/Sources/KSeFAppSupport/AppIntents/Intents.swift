import AppIntents
import Foundation
import KSeFDomain

/// Makes intents declared by this Swift package discoverable to app targets.
public struct KSeFAppIntentsPackage: AppIntentsPackage {
    public init() {}
}

/// Opens a specific authorized invoice via the app command layer.
public struct OpenInvoiceIntent: AppIntent {
    public static let title: LocalizedStringResource = "Open Invoice"
    public static let description = IntentDescription("Open an invoice in KSeFolio.")
    public static let openAppWhenRun = true

    @Parameter(title: "Invoice")
    public var invoice: InvoiceEntity

    @Dependency
    private var environment: AppEnvironment

    public init() {
        self.invoice = InvoiceEntity(
            id: "",
            invoiceNumber: "",
            counterpartyName: "",
            currencyCode: "PLN",
            grossAmount: "0"
        )
    }

    public init(invoice: InvoiceEntity) {
        self.invoice = invoice
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        environment.enqueue(.openInvoice(InvoiceID(rawValue: invoice.id)))
        return .result()
    }
}

/// Opens the reconciliation review inbox. Never confirms or rejects suggestions.
public struct OpenReconciliationInboxIntent: AppIntent {
    public static let title: LocalizedStringResource = "Open Reconciliation Inbox"
    public static let description = IntentDescription(
        "Open the reconciliation review queue."
    )
    public static let openAppWhenRun = true

    @Dependency
    private var environment: AppEnvironment

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        environment.enqueue(.openReconciliationInbox)
        return .result()
    }
}

/// Natural-language find → typed filter → bounded invoice list. No SQL.
public struct FindInvoicesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Find Invoices"
    public static let description = IntentDescription(
        "Find invoices with a natural-language query."
    )
    public static let openAppWhenRun = true

    @Parameter(title: "Query")
    public var query: String

    @Dependency
    private var environment: AppEnvironment

    public init() {
        self.query = ""
    }

    public init(query: String) {
        self.query = query
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<[InvoiceEntity]> {
        let interpreted = try await environment.interpretSearch(query)
        environment.enqueue(.findInvoices(interpreted.filter))
        let matches = environment.findInvoices(matching: interpreted.filter)
        return .result(value: matches.map(InvoiceEntity.init))
    }
}

/// Advisory overdue count / open total. No settlement mutation.
public struct ShowOverdueSummaryIntent: AppIntent {
    public static let title: LocalizedStringResource = "Show Overdue Summary"
    public static let description = IntentDescription(
        "Summarize overdue invoices from the local cache."
    )
    public static let openAppWhenRun = true

    @Dependency
    private var environment: AppEnvironment

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        environment.enqueue(.showOverdueSummary)
        let summary = environment.overdueSummary()
        let dialog: String
        if let total = summary.openTotal {
            dialog = String(
                localized: "\(summary.count) overdue invoices; open \(total.rawAmount) \(total.currency.rawValue)."
            )
        } else if summary.count == 0 {
            dialog = String(localized: "No overdue invoices.")
        } else {
            dialog = String(localized: "\(summary.count) overdue invoices (mixed currencies).")
        }
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

/// Catch-up sync for the current organization.
public struct RefreshOrganizationIntent: AppIntent {
    public static let title: LocalizedStringResource = "Refresh Organization"
    public static let description = IntentDescription(
        "Synchronize invoices and review data."
    )
    public static let openAppWhenRun = true

    @Dependency
    private var environment: AppEnvironment

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        environment.enqueue(.refreshOrganization)
        await environment.synchronize()
        return .result()
    }
}
