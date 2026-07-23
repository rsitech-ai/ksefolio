import Foundation

/// Pure local matching of a typed filter against cached invoice summaries.
/// `unsupportedClauses` never participate — they are UI-only warnings.
extension InvoiceFilter {
    /// Chip the UI can show and clear independently.
    public struct Chip: Identifiable, Hashable, Sendable {
        public enum Field: String, Sendable, Hashable {
            case direction
            case paymentStates
            case dueState
            case amount
            case counterpartyText
            case counterpartyNIP
            case ksefNumber
            case invoiceNumber
            case issuedRange
            case involvedInDocumentRelations
            case unsupported
        }

        public let field: Field
        public let label: String
        /// For `unsupported`, which clause string this chip represents.
        public let unsupportedValue: String?

        public var id: String {
            if let unsupportedValue {
                return "\(field.rawValue):\(unsupportedValue)"
            }
            return field.rawValue
        }

        public init(field: Field, label: String, unsupportedValue: String? = nil) {
            self.field = field
            self.label = label
            self.unsupportedValue = unsupportedValue
        }
    }

    /// Display chips for every set clause, including unsupported ones.
    public var chips: [Chip] {
        var result: [Chip] = []
        if let direction {
            result.append(
                Chip(
                    field: .direction,
                    label: String(localized: "Direction: \(direction.chipLabel)")
                )
            )
        }
        if !paymentStates.isEmpty {
            let labels = paymentStates.map(\.chipLabel).sorted().joined(separator: ", ")
            result.append(
                Chip(field: .paymentStates, label: String(localized: "Payment: \(labels)"))
            )
        }
        if let dueState {
            result.append(
                Chip(field: .dueState, label: String(localized: "Due: \(dueState.chipLabel)"))
            )
        }
        if let amount {
            let op = amount.comparison == .greaterThan ? ">" : "<"
            result.append(
                Chip(
                    field: .amount,
                    label: String(
                        localized: "Gross: \(op) \(amount.value.rawAmount) \(amount.value.currency.rawValue)"
                    )
                )
            )
        }
        if let counterpartyText, !counterpartyText.isEmpty {
            result.append(
                Chip(
                    field: .counterpartyText,
                    label: String(localized: "Counterparty: \(counterpartyText)")
                )
            )
        }
        if let counterpartyNIP {
            result.append(
                Chip(
                    field: .counterpartyNIP,
                    label: String(localized: "NIP: \(counterpartyNIP)")
                )
            )
        }
        if let ksefNumber {
            result.append(
                Chip(field: .ksefNumber, label: String(localized: "KSeF: \(ksefNumber)"))
            )
        }
        if let invoiceNumber {
            result.append(
                Chip(
                    field: .invoiceNumber,
                    label: String(localized: "Number: \(invoiceNumber)")
                )
            )
        }
        if issuedAfter != nil || issuedBefore != nil {
            let after = issuedAfter ?? "…"
            let before = issuedBefore ?? "…"
            result.append(
                Chip(
                    field: .issuedRange,
                    label: String(localized: "Issued: \(after) – \(before)")
                )
            )
        }
        if involvedInDocumentRelations {
            result.append(
                Chip(
                    field: .involvedInDocumentRelations,
                    label: String(localized: "Linked documents")
                )
            )
        }
        for clause in unsupportedClauses {
            result.append(
                Chip(
                    field: .unsupported,
                    label: String(localized: "Unsupported: \(clause)"),
                    unsupportedValue: clause
                )
            )
        }
        return result
    }

    /// Clears one chip field. Unsupported chips remove that clause string only.
    public mutating func clear(_ chip: Chip) {
        switch chip.field {
        case .direction: direction = nil
        case .paymentStates: paymentStates = []
        case .dueState: dueState = nil
        case .amount: amount = nil
        case .counterpartyText: counterpartyText = nil
        case .counterpartyNIP: counterpartyNIP = nil
        case .ksefNumber: ksefNumber = nil
        case .invoiceNumber: invoiceNumber = nil
        case .issuedRange:
            issuedAfter = nil
            issuedBefore = nil
        case .involvedInDocumentRelations:
            involvedInDocumentRelations = false
        case .unsupported:
            if let value = chip.unsupportedValue {
                unsupportedClauses.removeAll { $0 == value }
            } else {
                unsupportedClauses = []
            }
        }
    }

    /// Whether `invoice` satisfies every *supported* clause.
    /// - Parameter relatedInvoiceIDs: local set of IDs known to participate in
    ///   a document relation (from opened invoice detail). Used only when
    ///   `involvedInDocumentRelations` is set.
    public func matches(
        _ invoice: InvoiceSummary,
        today: String,
        relatedInvoiceIDs: Set<InvoiceID> = []
    ) -> Bool {
        if let direction, invoice.direction != direction { return false }
        if !paymentStates.isEmpty, !paymentStates.contains(invoice.paymentState) {
            return false
        }
        if let dueState {
            guard Self.derivedDueState(of: invoice, today: today) == dueState else {
                return false
            }
        }
        if let amount {
            guard invoice.grossAmount.currency == amount.value.currency else { return false }
            switch amount.comparison {
            case .greaterThan:
                if !(invoice.grossAmount.decimalValue > amount.value.decimalValue) {
                    return false
                }
            case .lessThan:
                if !(invoice.grossAmount.decimalValue < amount.value.decimalValue) {
                    return false
                }
            }
        }
        if let counterpartyText, !counterpartyText.isEmpty {
            if !invoice.counterpartyName.localizedCaseInsensitiveContains(counterpartyText) {
                return false
            }
        }
        if let counterpartyNIP {
            guard invoice.counterpartyNIP == counterpartyNIP else { return false }
        }
        if let ksefNumber {
            guard invoice.ksefNumber == ksefNumber else { return false }
        }
        if let invoiceNumber {
            if !invoice.invoiceNumber.localizedCaseInsensitiveContains(invoiceNumber) {
                return false
            }
        }
        if let issuedAfter, invoice.issueDate < issuedAfter { return false }
        if let issuedBefore, invoice.issueDate > issuedBefore { return false }
        if involvedInDocumentRelations, !relatedInvoiceIDs.contains(invoice.id) {
            return false
        }
        return true
    }

    /// Filters a local cache. O(n) scan — fine until the list needs an index.
    public func applying(
        to invoices: [InvoiceSummary],
        today: String,
        relatedInvoiceIDs: Set<InvoiceID> = []
    ) -> [InvoiceSummary] {
        // ponytail: O(n) linear scan; FTS/index when cache size hurts scroll.
        invoices.filter { matches($0, today: today, relatedInvoiceIDs: relatedInvoiceIDs) }
    }

    /// Local due-state derivation for display/filter only (not settlement truth).
    public static func derivedDueState(
        of invoice: InvoiceSummary,
        today: String
    ) -> DueState? {
        guard let dueDate = invoice.dueDate else { return .notDue }
        if dueDate < today { return .overdue }
        guard let horizon = Self.isoDate(today, addingDays: 7) else { return .notDue }
        if dueDate <= horizon { return .dueSoon }
        return .notDue
    }

    private static func isoDate(_ today: String, addingDays days: Int) -> String? {
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        let calendar = Calendar(identifier: .gregorian)
        components.calendar = calendar
        guard let date = components.date,
              let shifted = calendar.date(byAdding: .day, value: days, to: date)
        else { return nil }
        let y = calendar.component(.year, from: shifted)
        let m = calendar.component(.month, from: shifted)
        let d = calendar.component(.day, from: shifted)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}

extension InvoiceDirection {
    fileprivate var chipLabel: String {
        switch self {
        case .payable: String(localized: "Payables")
        case .receivable: String(localized: "Receivables")
        case .unknown(let raw): raw
        }
    }
}

extension PaymentState {
    fileprivate var chipLabel: String {
        switch self {
        case .unverified: String(localized: "Unverified")
        case .unpaid: String(localized: "Unpaid")
        case .partiallyPaid: String(localized: "Partially paid")
        case .paid: String(localized: "Paid")
        case .overpaid: String(localized: "Overpaid")
        case .unknown(let raw): raw
        }
    }
}

extension DueState {
    fileprivate var chipLabel: String {
        switch self {
        case .notDue: String(localized: "Not due")
        case .dueSoon: String(localized: "Due soon")
        case .overdue: String(localized: "Overdue")
        }
    }
}
