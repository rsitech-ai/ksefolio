import Foundation
import KSeFDomain

/// Validated one-to-many bank→invoice allocation draft (design §8.6 / §18.2).
public struct SplitAllocationDraft: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable {
        public var id: UUID
        public var invoiceID: InvoiceID?
        public var amountText: String
        public init(id: UUID = UUID(), invoiceID: InvoiceID? = nil, amountText: String = "") {
            self.id = id; self.invoiceID = invoiceID; self.amountText = amountText
        }
    }
    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case needTwoLines, missingInvoice, duplicateInvoice, emptyAmount, invalidAmount
        case nonPositiveAmount, doesNotConserve, exceedsAvailable, exceedsOpen(InvoiceID)
        case needsOverpaymentConsent(InvoiceID)
        /// Closed catalog keys; shown on split-allocation editor validation banners.
        public var description: String {
            switch self {
            case .needTwoLines:
                String(localized: "Add at least two invoice lines.")
            case .missingInvoice:
                String(localized: "Choose an invoice for every line.")
            case .duplicateInvoice:
                String(localized: "Each invoice may appear only once.")
            case .emptyAmount:
                String(localized: "Enter an amount for every line.")
            case .invalidAmount:
                String(localized: "Amounts must be decimal strings (e.g. 12.34).")
            case .nonPositiveAmount:
                String(localized: "Each amount must be greater than zero.")
            case .doesNotConserve:
                String(localized: "Line amounts must sum exactly to available.")
            case .exceedsAvailable:
                String(localized: "Total exceeds bank available amount.")
            case .exceedsOpen:
                String(localized: "A line exceeds that invoice's open balance.")
            case .needsOverpaymentConsent:
                String(localized: "A line exceeds open balance — confirm overpayment to continue.")
            }
        }
    }
    public struct ValidatedLine: Sendable, Equatable {
        public let invoiceID: InvoiceID
        public let amount: Money
        public let expectedResourceVersion: String
        public let allowOverpayment: Bool
        public let excess: Decimal
        public init(invoiceID: InvoiceID, amount: Money, expectedResourceVersion: String, allowOverpayment: Bool = false, excess: Decimal = 0) {
            self.invoiceID = invoiceID; self.amount = amount
            self.expectedResourceVersion = expectedResourceVersion
            self.allowOverpayment = allowOverpayment; self.excess = excess
        }
    }
    public var lines: [Line]
    public var note: String
    public init(lines: [Line] = [Line(), Line()], note: String = "") { self.lines = lines; self.note = note }
    public func validated(available: Money, openByInvoice: [InvoiceID: (open: Money, version: String)], allowOverpayment: Bool = false) -> Result<[ValidatedLine], ValidationError> {
        guard lines.count >= 2 else { return .failure(.needTwoLines) }
        var seen = Set<InvoiceID>(); var parsed: [ValidatedLine] = []; var total = Decimal.zero
        for line in lines {
            guard let invoiceID = line.invoiceID else { return .failure(.missingInvoice) }
            guard seen.insert(invoiceID).inserted else { return .failure(.duplicateInvoice) }
            let trimmed = line.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(.emptyAmount) }
            guard Money.isValidAmountString(trimmed), let money = Money(rawAmount: trimmed, currency: available.currency) else { return .failure(.invalidAmount) }
            guard money.decimalValue > 0 else { return .failure(.nonPositiveAmount) }
            guard let meta = openByInvoice[invoiceID] else { return .failure(.missingInvoice) }
            guard meta.open.currency == available.currency else { return .failure(.invalidAmount) }
            var excess = Decimal.zero; var lineAllows = false
            if money.decimalValue > meta.open.decimalValue {
                if !allowOverpayment { return .failure(.needsOverpaymentConsent(invoiceID)) }
                excess = money.decimalValue - meta.open.decimalValue; lineAllows = true
            }
            total += money.decimalValue
            parsed.append(ValidatedLine(invoiceID: invoiceID, amount: money, expectedResourceVersion: meta.version, allowOverpayment: lineAllows, excess: excess))
        }
        if total > available.decimalValue { return .failure(.exceedsAvailable) }
        if total != available.decimalValue { return .failure(.doesNotConserve) }
        return .success(parsed)
    }
}
