import Foundation

/// Exact monetary value. The server's decimal string is preserved verbatim so
/// display never re-rounds; `Decimal` is used for comparisons and arithmetic.
/// `Double`/`Float` are never involved.
public struct Money: Sendable, Hashable, Codable {
    public let rawAmount: String
    public let currency: CurrencyCode
    public let decimalValue: Decimal

    /// Fails unless `rawAmount` matches `^-?[0-9]+(\.[0-9]+)?$`.
    public init?(rawAmount: String, currency: CurrencyCode) {
        guard Money.isValidAmountString(rawAmount),
              let decimal = Decimal(string: rawAmount, locale: nil)
        else { return nil }
        self.rawAmount = rawAmount
        self.currency = currency
        self.decimalValue = decimal
    }

    public static func isValidAmountString(_ s: String) -> Bool {
        var rest = Substring(s)
        if rest.first == "-" { rest = rest.dropFirst() }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    public var isZero: Bool { decimalValue == .zero }
    public var isNegative: Bool { decimalValue < .zero }

    /// Exact sum. Returns nil on currency mismatch; callers must surface that
    /// as an error, never coerce.
    public func adding(_ other: Money) -> Money? {
        guard other.currency == currency else { return nil }
        let sum = decimalValue + other.decimalValue
        return Money(rawAmount: "\(sum)", currency: currency)
    }

    private enum CodingKeys: String, CodingKey {
        case rawAmount = "amount"
        case currency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .rawAmount)
        let currency = try container.decode(CurrencyCode.self, forKey: .currency)
        guard let money = Money(rawAmount: raw, currency: currency) else {
            throw DecodingError.dataCorruptedError(
                forKey: .rawAmount,
                in: container,
                debugDescription: "Invalid decimal amount string: \(raw)"
            )
        }
        self = money
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rawAmount, forKey: .rawAmount)
        try container.encode(currency, forKey: .currency)
    }
}

/// ISO 4217 currency code, e.g. "PLN".
public struct CurrencyCode: Sendable, Hashable, Codable, RawRepresentable,
    ExpressibleByStringLiteral
{
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public static let pln: CurrencyCode = "PLN"
    public static let eur: CurrencyCode = "EUR"

    public var isWellFormed: Bool {
        rawValue.count == 3 && rawValue.allSatisfy { $0.isUppercase && $0.isLetter }
    }
}
