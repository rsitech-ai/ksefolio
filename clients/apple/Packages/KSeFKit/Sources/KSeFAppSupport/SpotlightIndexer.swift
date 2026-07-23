import Foundation
import KSeFDomain

/// Organization Spotlight policy. Indexing is opt-in; default is off.
public enum SpotlightIndexingPolicy: String, Sendable, Equatable, Codable {
    case disabled
    case enabled
}

/// Minimal record that would be indexed when policy allows.
public struct SpotlightInvoiceItem: Sendable, Equatable {
    public let id: InvoiceID
    public let invoiceNumber: String
    public let ksefNumber: String?
    public let counterpartyName: String
    public let issueDate: String
    public let dueDate: String?

    public init(from invoice: InvoiceSummary) {
        id = invoice.id
        invoiceNumber = invoice.invoiceNumber
        ksefNumber = invoice.ksefNumber
        counterpartyName = invoice.counterpartyName
        issueDate = invoice.issueDate
        dueDate = invoice.dueDate
    }
}

/// Test double / sink for indexed items. Production can swap for CSSearchableIndex.
public protocol SpotlightIndexing: Sendable {
    func replaceAll(_ items: [SpotlightInvoiceItem]) async
    var indexedItems: [SpotlightInvoiceItem] { get async }
}

/// In-memory recorder used by tests and as the default no-Core-Spotlight sink.
public actor RecordingSpotlightStore: SpotlightIndexing {
    public private(set) var indexedItems: [SpotlightInvoiceItem] = []

    public init() {}

    public func replaceAll(_ items: [SpotlightInvoiceItem]) async {
        indexedItems = items
    }
}

/// Rebuilds the Spotlight surface. When policy is `.disabled`, the index is cleared
/// and nothing is written — amounts, bank titles, and raw XML are never indexed.
public final class SpotlightIndexer: Sendable {
    private let store: any SpotlightIndexing

    public init(store: any SpotlightIndexing = RecordingSpotlightStore()) {
        self.store = store
    }

    public func rebuild(
        from invoices: [InvoiceSummary],
        policy: SpotlightIndexingPolicy
    ) async {
        guard policy == .enabled else {
            await store.replaceAll([])
            return
        }
        // Allowed fields only — no amounts, IBAN, bank titles, or raw XML.
        let items = invoices.map(SpotlightInvoiceItem.init(from:))
        await store.replaceAll(items)
    }
}
