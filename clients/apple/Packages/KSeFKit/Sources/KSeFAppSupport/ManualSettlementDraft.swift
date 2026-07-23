import Foundation
import KSeFDomain

/// Validated draft for `POST /v1/settlements/manual`.
/// Amount is Decimal-only (`Money`); never BinaryFloatingPoint.
public struct ManualSettlementDraft: Sendable, Equatable {
    public enum Method: String, Sendable, CaseIterable, Identifiable {
        case cash
        case card
        case compensation
        case other

        public var id: String { rawValue }

        /// English source key resolved via app String Catalog (`Localizable.xcstrings`).
        /// Uses "Cash payment" (not "Cash") so widget funds chrome ("Cash" → "Środki") stays distinct.
        public var label: String {
            switch self {
            case .cash: String(localized: "Cash payment")
            case .card: String(localized: "Card")
            case .compensation: String(localized: "Compensation")
            case .other: String(localized: "Other")
            }
        }
    }

    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case emptyAmount
        case invalidAmount
        case nonPositiveAmount
        case noteRequiredForOther

        /// English source key resolved via app String Catalog when shown in UI.
        public var description: String {
            switch self {
            case .emptyAmount: String(localized: "Enter an amount.")
            case .invalidAmount: String(localized: "Amount must be a decimal string (e.g. 12.34).")
            case .nonPositiveAmount: String(localized: "Amount must be greater than zero.")
            case .noteRequiredForOther: String(localized: "Add a note when method is Other.")
            }
        }
    }

    public var amountText: String
    public var method: Method
    public var note: String

    public init(amountText: String = "", method: Method = .cash, note: String = "") {
        self.amountText = amountText
        self.method = method
        self.note = note
    }

    /// Parse and validate. Returns exact `Money` for the invoice currency.
    public func validatedMoney(currency: CurrencyCode) -> Result<Money, ValidationError> {
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyAmount) }
        // Locale separators are not accepted — wire format is `.` only.
        guard Money.isValidAmountString(trimmed),
              let money = Money(rawAmount: trimmed, currency: currency)
        else { return .failure(.invalidAmount) }
        guard money.decimalValue > 0 else { return .failure(.nonPositiveAmount) }
        if method == .other, note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.noteRequiredForOther)
        }
        return .success(money)
    }
}
