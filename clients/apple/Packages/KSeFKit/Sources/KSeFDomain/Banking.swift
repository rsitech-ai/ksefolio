import Foundation

/// Opaque bank-transaction identifier from the server.
public struct BankTransactionID: Sendable, Hashable, Codable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// Cached projection of a bank transaction from the change feed or list API.
public struct BankTransactionSummary: Sendable, Hashable, Codable, Identifiable {
    public let id: BankTransactionID
    public let organizationID: OrganizationID
    public let bookingDate: String
    public let amount: Money
    /// Remaining allocatable value. Falls back to `amount` when absent (old cache).
    public let availableAmount: Money
    public let credit: Bool
    public let remittance: String?
    public let counterpartyName: String?
    public let classification: String?
    public let classificationNote: String?
    public let resourceVersion: String

    public init(
        id: BankTransactionID,
        organizationID: OrganizationID,
        bookingDate: String,
        amount: Money,
        availableAmount: Money? = nil,
        credit: Bool,
        remittance: String? = nil,
        counterpartyName: String? = nil,
        classification: String? = nil,
        classificationNote: String? = nil,
        resourceVersion: String
    ) {
        self.id = id
        self.organizationID = organizationID
        self.bookingDate = bookingDate
        self.amount = amount
        self.availableAmount = availableAmount ?? amount
        self.credit = credit
        self.remittance = remittance
        self.counterpartyName = counterpartyName
        self.classification = classification
        self.classificationNote = classificationNote
        self.resourceVersion = resourceVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id, organizationID, bookingDate, amount, availableAmount
        case credit, remittance, counterpartyName, classification, classificationNote
        case resourceVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(BankTransactionID.self, forKey: .id)
        organizationID = try container.decode(OrganizationID.self, forKey: .organizationID)
        bookingDate = try container.decode(String.self, forKey: .bookingDate)
        amount = try container.decode(Money.self, forKey: .amount)
        availableAmount = try container.decodeIfPresent(Money.self, forKey: .availableAmount) ?? amount
        credit = try container.decode(Bool.self, forKey: .credit)
        remittance = try container.decodeIfPresent(String.self, forKey: .remittance)
        counterpartyName = try container.decodeIfPresent(String.self, forKey: .counterpartyName)
        classification = try container.decodeIfPresent(String.self, forKey: .classification)
        classificationNote = try container.decodeIfPresent(String.self, forKey: .classificationNote)
        resourceVersion = try container.decode(String.self, forKey: .resourceVersion)
    }
}

/// One scored feature that contributed to a suggestion's confidence.
public struct FeatureContribution: Sendable, Hashable, Codable {
    public let code: String
    public let points: Int

    public init(code: String, points: Int) {
        self.code = code
        self.points = points
    }
}

/// Pending reconciliation suggestion awaiting confirm/reject.
public struct ReconciliationSuggestion: Sendable, Hashable, Codable, Identifiable {
    public let id: SuggestionID
    /// Present on change-feed payloads; absent on inbox API rows.
    public let organizationID: OrganizationID?
    public let bankTransactionID: BankTransactionID
    public let invoiceID: InvoiceID
    public let confidence: Int
    public let engineVersion: String
    public let features: [FeatureContribution]
    public let proposedAmount: Money?
    public let resourceVersion: String

    public init(
        id: SuggestionID,
        organizationID: OrganizationID? = nil,
        bankTransactionID: BankTransactionID,
        invoiceID: InvoiceID,
        confidence: Int,
        engineVersion: String,
        features: [FeatureContribution] = [],
        proposedAmount: Money? = nil,
        resourceVersion: String
    ) {
        self.id = id
        self.organizationID = organizationID
        self.bankTransactionID = bankTransactionID
        self.invoiceID = invoiceID
        self.confidence = confidence
        self.engineVersion = engineVersion
        self.features = features
        self.proposedAmount = proposedAmount
        self.resourceVersion = resourceVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id, organizationID, bankTransactionID, invoiceID, confidence, engineVersion
        case features, proposedAmount, resourceVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(SuggestionID.self, forKey: .id)
        organizationID = try container.decodeIfPresent(OrganizationID.self, forKey: .organizationID)
        bankTransactionID = try container.decode(BankTransactionID.self, forKey: .bankTransactionID)
        invoiceID = try container.decode(InvoiceID.self, forKey: .invoiceID)
        confidence = try container.decode(Int.self, forKey: .confidence)
        engineVersion = try container.decode(String.self, forKey: .engineVersion)
        features = try container.decodeIfPresent([FeatureContribution].self, forKey: .features) ?? []
        proposedAmount = try container.decodeIfPresent(Money.self, forKey: .proposedAmount)
        resourceVersion = try container.decode(String.self, forKey: .resourceVersion)
    }
}

/// Authoritative review outcome from the server; never inferred locally.
public enum SuggestionReviewStatus: Sendable, Hashable, Codable {
    case confirmed
    case rejected
    case unknown(rawValue: String)

    public init(rawValue: String) {
        switch rawValue {
        case "confirmed": self = .confirmed
        case "rejected": self = .rejected
        default: self = .unknown(rawValue: rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .confirmed: "confirmed"
        case .rejected: "rejected"
        case .unknown(let rawValue): rawValue
        }
    }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
