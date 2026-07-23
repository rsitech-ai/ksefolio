import Foundation
import KSeFDomain

/// Decimal-only wire text (design §18.2 partial payment).
/// Caps at `max` = min(bank available, invoice open).
public struct PartialAllocationAmountDraft: Sendable, Equatable {
    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case emptyAmount
        case invalidAmount
        case nonPositiveAmount
        case exceedsMax
        case currencyMismatch

        public var description: String {
            switch self {
            case .emptyAmount:
                String(localized: "Enter an amount.")
            case .invalidAmount:
                String(localized: "Amount must be a decimal string (e.g. 12.34).")
            case .nonPositiveAmount:
                String(localized: "Amount must be greater than zero.")
            case .exceedsMax:
                String(localized: "Amount exceeds min(available, open).")
            case .currencyMismatch:
                String(localized: "Currency must match the suggestion.")
            }
        }
    }

    public var amountText: String

    public init(amountText: String = "") {
        self.amountText = amountText
    }

    public init(defaultingTo max: Money) {
        self.amountText = max.rawAmount
    }

    public func validated(max: Money) -> Result<Money, ValidationError> {
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyAmount) }
        guard Money.isValidAmountString(trimmed),
              let money = Money(rawAmount: trimmed, currency: max.currency)
        else { return .failure(.invalidAmount) }
        guard money.decimalValue > 0 else { return .failure(.nonPositiveAmount) }
        guard money.currency == max.currency else { return .failure(.currencyMismatch) }
        if money.decimalValue > max.decimalValue {
            return .failure(.exceedsMax)
        }
        return .success(money)
    }
}
