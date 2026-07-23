import Foundation

/// Typed invoice filter. This is the only structure natural-language search is
/// allowed to produce; it can never contain SQL or arbitrary API parameters.
public struct InvoiceFilter: Sendable, Hashable, Codable {
    public enum AmountComparison: String, Sendable, Codable {
        case greaterThan
        case lessThan
    }

    public struct AmountClause: Sendable, Hashable, Codable {
        public let comparison: AmountComparison
        public let value: Money

        public init(comparison: AmountComparison, value: Money) {
            self.comparison = comparison
            self.value = value
        }
    }

    public var direction: InvoiceDirection?
    public var paymentStates: Set<PaymentState>
    public var dueState: DueState?
    public var amount: AmountClause?
    public var counterpartyText: String?
    public var counterpartyNIP: String?
    public var ksefNumber: String?
    public var invoiceNumber: String?
    public var issuedAfter: String?
    public var issuedBefore: String?
    /// Local-only: invoices known to participate in a document relation
    /// (populated when detail with relations is opened). Not a server filter.
    public var involvedInDocumentRelations: Bool
    /// Clauses the interpreter understood as requests but cannot express.
    /// The UI must show these explicitly rather than silently dropping them.
    public var unsupportedClauses: [String]

    public init(
        direction: InvoiceDirection? = nil,
        paymentStates: Set<PaymentState> = [],
        dueState: DueState? = nil,
        amount: AmountClause? = nil,
        counterpartyText: String? = nil,
        counterpartyNIP: String? = nil,
        ksefNumber: String? = nil,
        invoiceNumber: String? = nil,
        issuedAfter: String? = nil,
        issuedBefore: String? = nil,
        involvedInDocumentRelations: Bool = false,
        unsupportedClauses: [String] = []
    ) {
        self.direction = direction
        self.paymentStates = paymentStates
        self.dueState = dueState
        self.amount = amount
        self.counterpartyText = counterpartyText
        self.counterpartyNIP = counterpartyNIP
        self.ksefNumber = ksefNumber
        self.invoiceNumber = invoiceNumber
        self.issuedAfter = issuedAfter
        self.issuedBefore = issuedBefore
        self.involvedInDocumentRelations = involvedInDocumentRelations
        self.unsupportedClauses = unsupportedClauses
    }

    public var isEmpty: Bool {
        self == InvoiceFilter()
    }
}
