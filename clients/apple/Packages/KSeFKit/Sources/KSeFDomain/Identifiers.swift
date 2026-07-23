/// Typed identifiers. Opaque strings from the server; never parsed for meaning.
public struct InvoiceID: Sendable, Hashable, Codable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct OrganizationID: Sendable, Hashable, Codable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct SuggestionID: Sendable, Hashable, Codable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// Server-issued capability identifier, e.g. `invoice.read`.
public struct Capability: Sendable, Hashable, Codable, RawRepresentable,
    ExpressibleByStringLiteral
{
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public static let invoiceRead: Capability = "invoice.read"
    public static let settlementCreate: Capability = "settlement.create"
    public static let settlementReverse: Capability = "settlement.reverse"
    public static let reconciliationReview: Capability = "reconciliation.review"
}
