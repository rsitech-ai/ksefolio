/// States decoded from the server. Unknown raw values are preserved, never
/// dropped, so a newer server cannot silently change client behavior.
public enum PaymentState: Sendable, Hashable, Codable {
    case unverified
    case unpaid
    case partiallyPaid
    case paid
    case overpaid
    case unknown(rawValue: String)

    public init(rawValue: String) {
        switch rawValue {
        case "unverified": self = .unverified
        case "unpaid": self = .unpaid
        case "partiallyPaid": self = .partiallyPaid
        case "paid": self = .paid
        case "overpaid": self = .overpaid
        default: self = .unknown(rawValue: rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .unverified: "unverified"
        case .unpaid: "unpaid"
        case .partiallyPaid: "partiallyPaid"
        case .paid: "paid"
        case .overpaid: "overpaid"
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

public enum InvoiceDirection: Sendable, Hashable, Codable {
    case receivable
    case payable
    case unknown(rawValue: String)

    public init(rawValue: String) {
        switch rawValue {
        case "receivable": self = .receivable
        case "payable": self = .payable
        default: self = .unknown(rawValue: rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .receivable: "receivable"
        case .payable: "payable"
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

/// Due state is computed by the server or derived locally for display only.
public enum DueState: String, Sendable, Hashable, Codable {
    case notDue
    case dueSoon
    case overdue
}
