import Foundation
import KSeFDomain

/// Draft filter produced by a model before schema validation. Mirrors
/// `InvoiceFilter` fields as optional strings so stubs and FM adapters share one path.
public struct InvoiceFilterDraft: Sendable, Equatable {
    public var direction: String?
    public var paymentStates: [String]
    public var dueState: String?
    public var amountComparison: String?
    public var amountValue: String?
    public var amountCurrency: String?
    public var counterpartyText: String?
    public var counterpartyNIP: String?
    public var ksefNumber: String?
    public var invoiceNumber: String?
    public var issuedAfter: String?
    public var issuedBefore: String?
    public var unsupportedClauses: [String]

    public init(
        direction: String? = nil,
        paymentStates: [String] = [],
        dueState: String? = nil,
        amountComparison: String? = nil,
        amountValue: String? = nil,
        amountCurrency: String? = nil,
        counterpartyText: String? = nil,
        counterpartyNIP: String? = nil,
        ksefNumber: String? = nil,
        invoiceNumber: String? = nil,
        issuedAfter: String? = nil,
        issuedBefore: String? = nil,
        unsupportedClauses: [String] = []
    ) {
        self.direction = direction
        self.paymentStates = paymentStates
        self.dueState = dueState
        self.amountComparison = amountComparison
        self.amountValue = amountValue
        self.amountCurrency = amountCurrency
        self.counterpartyText = counterpartyText
        self.counterpartyNIP = counterpartyNIP
        self.ksefNumber = ksefNumber
        self.invoiceNumber = invoiceNumber
        self.issuedAfter = issuedAfter
        self.issuedBefore = issuedBefore
        self.unsupportedClauses = unsupportedClauses
    }
}

/// Fail-closed mapping from model drafts into typed filters.
public enum InvoiceFilterValidator {
    public static func validated(_ draft: InvoiceFilterDraft) throws -> InvoiceFilter {
        var filter = InvoiceFilter(unsupportedClauses: draft.unsupportedClauses)

        if let raw = draft.direction?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty
        {
            let direction = InvoiceDirection(rawValue: raw)
            guard direction != .unknown(rawValue: raw) else {
                throw IntelligenceError.invalidModelOutput(reason: "unknown direction: \(raw)")
            }
            filter.direction = direction
        }

        for raw in draft.paymentStates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let state = PaymentState(rawValue: trimmed)
            if case .unknown = state {
                throw IntelligenceError.invalidModelOutput(reason: "unknown paymentState: \(trimmed)")
            }
            filter.paymentStates.insert(state)
        }

        if let raw = draft.dueState?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty
        {
            guard let due = DueState(rawValue: raw) else {
                throw IntelligenceError.invalidModelOutput(reason: "unknown dueState: \(raw)")
            }
            filter.dueState = due
        }

        let hasAmountBits =
            draft.amountComparison != nil || draft.amountValue != nil || draft.amountCurrency != nil
        if hasAmountBits {
            guard let comparisonRaw = draft.amountComparison,
                  let comparison = InvoiceFilter.AmountComparison(rawValue: comparisonRaw)
            else {
                throw IntelligenceError.invalidModelOutput(reason: "invalid amount comparison")
            }
            guard let valueRaw = draft.amountValue,
                  Money.isValidAmountString(valueRaw)
            else {
                throw IntelligenceError.invalidModelOutput(reason: "invalid amount value")
            }
            let currencyRaw = (draft.amountCurrency ?? "PLN").uppercased()
            let currency = CurrencyCode(rawValue: currencyRaw)
            guard currency.isWellFormed else {
                throw IntelligenceError.invalidModelOutput(reason: "invalid amount currency")
            }
            guard let money = Money(rawAmount: valueRaw, currency: currency) else {
                throw IntelligenceError.invalidModelOutput(reason: "amount failed Money init")
            }
            filter.amount = .init(comparison: comparison, value: money)
        }

        if let nip = draft.counterpartyNIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !nip.isEmpty
        {
            guard PolishIdentifiers.isValidNIP(nip) else {
                throw IntelligenceError.invalidModelOutput(reason: "invalid NIP")
            }
            filter.counterpartyNIP = nip.filter(\.isNumber)
        }

        if let ksef = draft.ksefNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ksef.isEmpty
        {
            guard PolishIdentifiers.looksLikeKSeFNumber(ksef) else {
                throw IntelligenceError.invalidModelOutput(reason: "invalid KSeF number shape")
            }
            filter.ksefNumber = ksef
        }

        if let text = draft.counterpartyText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty
        {
            filter.counterpartyText = text
        }
        if let number = draft.invoiceNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !number.isEmpty
        {
            filter.invoiceNumber = number
        }

        if let after = draft.issuedAfter {
            filter.issuedAfter = try isoDate(after, field: "issuedAfter")
        }
        if let before = draft.issuedBefore {
            filter.issuedBefore = try isoDate(before, field: "issuedBefore")
        }
        if let after = filter.issuedAfter, let before = filter.issuedBefore, after > before {
            throw IntelligenceError.invalidModelOutput(reason: "issuedAfter after issuedBefore")
        }

        return filter
    }

    private static func isoDate(_ raw: String, field: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) })
        else {
            throw IntelligenceError.invalidModelOutput(reason: "invalid \(field) date")
        }
        return trimmed
    }
}

/// Rejects summaries that invent monetary amounts not present in the source fields.
/// ponytail: only fractional / grouped amount tokens are checked so invoice numbers
/// and ISO dates do not false-positive; upgrade to full NER if models start
/// inventing bare integers as money.
public enum SummaryGrounding {
    public static func validate(text: String, against input: InvoiceSummaryInput) throws {
        let allowed = allowedAmountTokens(in: input)
        for token in amountTokens(in: text) where !allowed.contains(token) {
            throw IntelligenceError.ungroundedOutput(reason: "invented amount \(token)")
        }
    }

    static func allowedAmountTokens(in input: InvoiceSummaryInput) -> Set<String> {
        [
            normalizeAmountToken(input.grossAmount.rawAmount),
            normalizeAmountToken(input.openAmount.rawAmount),
        ]
    }

    static func amountTokens(in text: String) -> [String] {
        // Require a decimal/comma fraction or a thousands separator so "FV/12" stays quiet.
        let pattern = #"(?<![\w.])-?\d{1,3}(?:[ ,]\d{3})+(?:[.,]\d+)?|(?<![\w.])-?\d+[.,]\d+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .compactMap { match -> String? in
                let raw = ns.substring(with: match.range)
                guard let normalized = DeterministicSearchInterpreter.normalizeAmount(raw)
                    ?? (Money.isValidAmountString(raw) ? raw : nil)
                else { return nil }
                return normalizeAmountToken(normalized)
            }
    }

    private static func normalizeAmountToken(_ raw: String) -> String {
        if let decimal = Decimal(string: raw, locale: nil) {
            return "\(decimal)"
        }
        return raw
    }
}
