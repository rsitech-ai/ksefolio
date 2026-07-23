import Foundation
import KSeFDomain

/// Validated many-to-one bank→invoice allocation draft (design §18.2).
public struct CombineAllocationDraft: Sendable, Equatable {
    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case needTwoSources, emptySelection, exceedsOpen, needsOverpaymentConsent(excess: Decimal), currencyMismatch
        /// Closed catalog keys; shown on combine-allocation editor validation banners.
        public var description: String {
            switch self {
            case .needTwoSources:
                String(localized: "Select at least two unmatched bank transactions.")
            case .emptySelection:
                String(localized: "Select bank transactions to allocate.")
            case .exceedsOpen:
                String(localized: "Selected available total exceeds invoice open balance.")
            case .needsOverpaymentConsent:
                String(localized: "Selected total exceeds open balance — confirm overpayment to continue.")
            case .currencyMismatch:
                String(localized: "Bank currency must match the invoice.")
            }
        }
    }
    public struct ValidatedSource: Sendable, Equatable {
        public let bankTransactionID: BankTransactionID
        public let amount: Money
        public let expectedResourceVersion: String
    }
    public var selectedIDs: Set<BankTransactionID>
    public var note: String
    public init(selectedIDs: Set<BankTransactionID> = [], note: String = "") { self.selectedIDs = selectedIDs; self.note = note }
    public mutating func toggle(_ id: BankTransactionID) { if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) } }
    public func validated(open: Money, expectedInvoiceResourceVersion: String, banksByID: [BankTransactionID: BankTransactionSummary], allowOverpayment: Bool = false) -> Result<(version: String, sources: [ValidatedSource], excess: Decimal), ValidationError> {
        _ = expectedInvoiceResourceVersion
        guard !open.isNegative, !open.isZero else { return .failure(.exceedsOpen) }
        guard !selectedIDs.isEmpty else { return .failure(.emptySelection) }
        guard selectedIDs.count >= 2 else { return .failure(.needTwoSources) }
        var sources: [ValidatedSource] = []; var total = Decimal.zero
        for id in selectedIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let bank = banksByID[id] else { return .failure(.emptySelection) }
            guard bank.availableAmount.currency == open.currency else { return .failure(.currencyMismatch) }
            let amount = bank.availableAmount
            guard amount.decimalValue > 0 else { return .failure(.emptySelection) }
            total += amount.decimalValue
            sources.append(ValidatedSource(bankTransactionID: id, amount: amount, expectedResourceVersion: bank.resourceVersion))
        }
        var excess = Decimal.zero
        if total > open.decimalValue {
            if !allowOverpayment { return .failure(.needsOverpaymentConsent(excess: total - open.decimalValue)) }
            excess = total - open.decimalValue
        }
        return .success((expectedInvoiceResourceVersion, sources, excess))
    }
}
