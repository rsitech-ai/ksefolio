import Foundation

/// One labeled field on a bank or invoice comparison panel.
public struct ReconciliationDetailLine: Sendable, Hashable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Deterministic evidence chip — label is a closed map of known feature codes;
/// unknown codes pass through unchanged (no invented reasons).
public struct ReconciliationEvidenceChip: Sendable, Hashable {
    public let code: String
    public let points: Int
    public let label: String

    public init(code: String, points: Int, label: String) {
        self.code = code
        self.points = points
        self.label = label
    }
}

/// Side-by-side bank vs invoice projection for a reconciliation suggestion.
public struct ReconciliationComparisonModel: Sendable, Hashable {
    public let suggestionID: SuggestionID
    public let invoiceID: InvoiceID
    public let bankTransactionID: BankTransactionID
    public let confidence: Int
    public let engineVersion: String
    public let resourceVersion: String
    public let proposedAmountText: String?
    public let evidenceChips: [ReconciliationEvidenceChip]
    /// True when bank currency ≠ invoice currency (or engine flagged FX_MISMATCH).
    /// Confirm is blocked — no silent FX conversion.
    public let fxMismatchBlocked: Bool
    public let fxMismatchSummary: String?
    public let bankAvailable: Bool
    public let invoiceAvailable: Bool
    public let bankLines: [ReconciliationDetailLine]
    public let invoiceLines: [ReconciliationDetailLine]

    public init(
        suggestionID: SuggestionID,
        invoiceID: InvoiceID,
        bankTransactionID: BankTransactionID,
        confidence: Int,
        engineVersion: String,
        resourceVersion: String,
        proposedAmountText: String?,
        evidenceChips: [ReconciliationEvidenceChip],
        fxMismatchBlocked: Bool = false,
        fxMismatchSummary: String? = nil,
        bankAvailable: Bool,
        invoiceAvailable: Bool,
        bankLines: [ReconciliationDetailLine],
        invoiceLines: [ReconciliationDetailLine]
    ) {
        self.suggestionID = suggestionID
        self.invoiceID = invoiceID
        self.bankTransactionID = bankTransactionID
        self.confidence = confidence
        self.engineVersion = engineVersion
        self.resourceVersion = resourceVersion
        self.proposedAmountText = proposedAmountText
        self.evidenceChips = evidenceChips
        self.fxMismatchBlocked = fxMismatchBlocked
        self.fxMismatchSummary = fxMismatchSummary
        self.bankAvailable = bankAvailable
        self.invoiceAvailable = invoiceAvailable
        self.bankLines = bankLines
        self.invoiceLines = invoiceLines
    }
}

/// Pure mapping from suggestion + cached summaries → comparison UI model.
public enum ReconciliationComparisonMapping {
    public static func make(
        suggestion: ReconciliationSuggestion,
        bank: BankTransactionSummary?,
        invoice: InvoiceSummary?
    ) -> ReconciliationComparisonModel {
        let fx = fxMismatch(suggestion: suggestion, bank: bank, invoice: invoice)
        return ReconciliationComparisonModel(
            suggestionID: suggestion.id,
            invoiceID: suggestion.invoiceID,
            bankTransactionID: suggestion.bankTransactionID,
            confidence: suggestion.confidence,
            engineVersion: suggestion.engineVersion,
            resourceVersion: suggestion.resourceVersion,
            proposedAmountText: suggestion.proposedAmount.map(moneyText),
            evidenceChips: suggestion.features.map(chip(from:)),
            fxMismatchBlocked: fx != nil,
            fxMismatchSummary: fx,
            bankAvailable: bank != nil,
            invoiceAvailable: invoice != nil,
            bankLines: bankLines(bank: bank, fallbackID: suggestion.bankTransactionID),
            invoiceLines: invoiceLines(invoice: invoice, fallbackID: suggestion.invoiceID)
        )
    }

    /// Closed feature-code → chip label map (design §22.3). Unknown codes stay raw.
    public static func evidenceLabel(forCode code: String) -> String {
        switch code {
        case "EXACT_KSEF_NUMBER": "KSeF number match"
        case "EXACT_INVOICE_NUMBER": "Invoice number match"
        case "EXACT_OPEN_AMOUNT": "Exact open amount"
        case "PARTIAL_OPEN_AMOUNT": "Partial open amount"
        case "EXACT_NIP": "NIP match"
        case "FX_MISMATCH": "Currency mismatch (FX)"
        default: code
        }
    }

    /// Engine FX_MISMATCH feature and/or cached bank≠invoice currencies.
    public static func fxMismatch(
        suggestion: ReconciliationSuggestion,
        bank: BankTransactionSummary?,
        invoice: InvoiceSummary?
    ) -> String? {
        let flagged = suggestion.features.contains { $0.code == "FX_MISMATCH" }
        if let bank, let invoice,
           bank.availableAmount.currency != invoice.openAmount.currency
        {
            let bankCurrency = bank.availableAmount.currency.rawValue
            let invoiceCurrency = invoice.openAmount.currency.rawValue
            return String(
                localized: "Bank \(bankCurrency) ≠ invoice \(invoiceCurrency) — confirm blocked (no FX conversion)"
            )
        }
        if flagged {
            return String(
                localized: "Bank and invoice currencies differ — confirm blocked (no FX conversion)"
            )
        }
        return nil
    }

    private static func chip(from feature: FeatureContribution) -> ReconciliationEvidenceChip {
        ReconciliationEvidenceChip(
            code: feature.code,
            points: feature.points,
            label: evidenceLabel(forCode: feature.code)
        )
    }

    private static func moneyText(_ money: Money) -> String {
        "\(money.rawAmount) \(money.currency.rawValue)"
    }

    /// Decimal `"\(100)"` drops trailing fraction digits; cash UI keeps two places.
    private static func moneyFromDecimal(_ value: Decimal, currency: CurrencyCode) -> Money? {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        guard let raw = formatter.string(from: NSDecimalNumber(decimal: value)) else {
            return nil
        }
        return Money(rawAmount: raw, currency: currency)
    }

    private static func bankLines(
        bank: BankTransactionSummary?,
        fallbackID: BankTransactionID
    ) -> [ReconciliationDetailLine] {
        guard let bank else {
            return [
                ReconciliationDetailLine(label: "ID", value: fallbackID.rawValue),
                ReconciliationDetailLine(label: "Status", value: "Not in local cache"),
            ]
        }
        var lines = [
            ReconciliationDetailLine(label: "ID", value: bank.id.rawValue),
            ReconciliationDetailLine(label: "Booking date", value: bank.bookingDate),
            ReconciliationDetailLine(label: "Amount", value: moneyText(bank.amount)),
            ReconciliationDetailLine(label: "Available", value: moneyText(bank.availableAmount)),
            ReconciliationDetailLine(label: "Direction", value: bank.credit ? "Credit" : "Debit"),
            ReconciliationDetailLine(
                label: "Counterparty",
                value: bank.counterpartyName ?? "—"
            ),
        ]
        if bank.availableAmount.decimalValue > 0,
           bank.availableAmount.decimalValue < bank.amount.decimalValue,
           let remainder = unmatchedRemainder(
            booked: bank.amount,
            available: bank.availableAmount
           )
        {
            lines.append(
                ReconciliationDetailLine(
                    label: "Unmatched remainder",
                    value: moneyText(remainder)
                )
            )
        }
        if let remittance = bank.remittance, !remittance.isEmpty {
            lines.append(ReconciliationDetailLine(label: "Remittance", value: remittance))
        }
        lines.append(
            ReconciliationDetailLine(label: "Version", value: bank.resourceVersion)
        )
        return lines
    }

    /// Bank available above invoice open (§18.2 overpayment remainder on bank).
    public static func overpaymentBankRemainder(
        bank: BankTransactionSummary?,
        invoice: InvoiceSummary?
    ) -> Money? {
        guard let bank, let invoice,
              bank.availableAmount.currency == invoice.openAmount.currency,
              bank.availableAmount.decimalValue > invoice.openAmount.decimalValue
        else { return nil }
        let rem = bank.availableAmount.decimalValue - invoice.openAmount.decimalValue
        return moneyFromDecimal(rem, currency: bank.availableAmount.currency)
    }

    /// Booked amount above still-available (already allocated portion of a bank tx).
    private static func unmatchedRemainder(booked: Money, available: Money) -> Money? {
        guard booked.currency == available.currency,
              booked.decimalValue > available.decimalValue
        else { return nil }
        let rem = booked.decimalValue - available.decimalValue
        return moneyFromDecimal(rem, currency: booked.currency)
    }

    private static func invoiceLines(
        invoice: InvoiceSummary?,
        fallbackID: InvoiceID
    ) -> [ReconciliationDetailLine] {
        guard let invoice else {
            return [
                ReconciliationDetailLine(label: "ID", value: fallbackID.rawValue),
                ReconciliationDetailLine(label: "Status", value: "Not in local cache"),
            ]
        }
        var lines = [
            ReconciliationDetailLine(label: "ID", value: invoice.id.rawValue),
            ReconciliationDetailLine(label: "Number", value: invoice.invoiceNumber),
            ReconciliationDetailLine(label: "Issue date", value: invoice.issueDate),
            ReconciliationDetailLine(label: "Gross", value: moneyText(invoice.grossAmount)),
            ReconciliationDetailLine(label: "Open", value: moneyText(invoice.openAmount)),
            ReconciliationDetailLine(label: "Counterparty", value: invoice.counterpartyName),
        ]
        if let nip = invoice.counterpartyNIP, !nip.isEmpty {
            lines.append(ReconciliationDetailLine(label: "NIP", value: nip))
        }
        if let due = invoice.dueDate, !due.isEmpty {
            lines.append(ReconciliationDetailLine(label: "Due", value: due))
        }
        if let ksef = invoice.ksefNumber, !ksef.isEmpty {
            lines.append(ReconciliationDetailLine(label: "KSeF", value: ksef))
        }
        lines.append(
            ReconciliationDetailLine(label: "Version", value: invoice.resourceVersion)
        )
        return lines
    }
}
