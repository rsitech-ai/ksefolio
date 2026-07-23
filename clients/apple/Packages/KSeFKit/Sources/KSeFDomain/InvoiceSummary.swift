import Foundation

/// Cached projection of a server invoice. All financial values are
/// server-computed; the client never derives balances.
public struct InvoiceSummary: Sendable, Hashable, Codable, Identifiable {
    public let id: InvoiceID
    public let organizationID: OrganizationID
    public let direction: InvoiceDirection
    public let counterpartyName: String
    public let counterpartyNIP: String?
    public let invoiceNumber: String
    public let ksefNumber: String?
    public let issueDate: String
    public let dueDate: String?
    public let grossAmount: Money
    public let openAmount: Money
    public let paymentState: PaymentState
    public let resourceVersion: String

    public init(
        id: InvoiceID,
        organizationID: OrganizationID,
        direction: InvoiceDirection,
        counterpartyName: String,
        counterpartyNIP: String? = nil,
        invoiceNumber: String,
        ksefNumber: String? = nil,
        issueDate: String,
        dueDate: String? = nil,
        grossAmount: Money,
        openAmount: Money,
        paymentState: PaymentState,
        resourceVersion: String
    ) {
        self.id = id
        self.organizationID = organizationID
        self.direction = direction
        self.counterpartyName = counterpartyName
        self.counterpartyNIP = counterpartyNIP
        self.invoiceNumber = invoiceNumber
        self.ksefNumber = ksefNumber
        self.issueDate = issueDate
        self.dueDate = dueDate
        self.grossAmount = grossAmount
        self.openAmount = openAmount
        self.paymentState = paymentState
        self.resourceVersion = resourceVersion
    }
}
