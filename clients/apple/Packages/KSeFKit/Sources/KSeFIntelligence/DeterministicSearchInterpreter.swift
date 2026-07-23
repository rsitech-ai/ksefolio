import Foundation
import KSeFDomain

/// Always-available search interpreter. It is the functional baseline and the
/// test oracle for AI providers: exact identifiers and keyword clauses are
/// recognized deterministically; anything it cannot express is surfaced in
/// `unsupportedClauses` instead of being dropped or guessed.
public struct DeterministicSearchInterpreter: SearchInterpreting {
    public static let providerID = "deterministic.search.v1"

    public init() {}

    public func interpret(
        _ text: String, context: SearchContext
    ) async throws -> InterpretedSearch {
        var filter = InvoiceFilter()
        var leftovers: [String] = []

        let tokens = Self.tokenize(text)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let lowered = token.lowercased()

            if token.hasPrefix("\"") && token.hasSuffix("\"") && token.count > 1 {
                filter.counterpartyText = String(token.dropFirst().dropLast())
            } else if PolishIdentifiers.looksLikeKSeFNumber(token) {
                filter.ksefNumber = token
            } else if PolishIdentifiers.isValidNIP(token) {
                filter.counterpartyNIP = token.filter(\.isNumber)
            } else if PolishIdentifiers.isValidIBAN(token) {
                filter.unsupportedClauses.append("IBAN filter: \(token)")
            } else if let direction = Self.directions[lowered] {
                filter.direction = direction
            } else if let state = Self.paymentStates[lowered] {
                filter.paymentStates.insert(state)
            } else if Self.overdueKeywords.contains(lowered) {
                filter.dueState = .overdue
            } else if let comparison = Self.comparisons[lowered],
                      let (clause, consumed) = Self.amountClause(
                          comparison: comparison,
                          following: tokens[(index + 1)...],
                          defaultCurrency: context.organizationCurrency
                      )
            {
                filter.amount = clause
                index += consumed
            } else if lowered == "last" || lowered == "previous",
                      index + 1 < tokens.count,
                      let range = Self.dateRange(
                          unit: tokens[index + 1].lowercased(), today: context.today
                      )
            {
                (filter.issuedAfter, filter.issuedBefore) = range
                index += 1
            } else if !Self.stopwords.contains(lowered) {
                leftovers.append(token)
            }
            index += 1
        }

        if filter.counterpartyText == nil, !leftovers.isEmpty {
            filter.counterpartyText = leftovers.joined(separator: " ")
        }

        return InterpretedSearch(
            filter: filter,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                execution: .deterministic,
                generatedAt: Date()
            )
        )
    }

    // MARK: - Vocabulary (English and Polish)

    private static let directions: [String: InvoiceDirection] = [
        "incoming": .payable, "purchases": .payable, "payable": .payable,
        "payables": .payable, "suppliers": .payable, "zakupowe": .payable,
        "kosztowe": .payable,
        "outgoing": .receivable, "sales": .receivable, "receivable": .receivable,
        "receivables": .receivable, "sprzedażowe": .receivable,
        "sprzedazowe": .receivable,
    ]

    private static let paymentStates: [String: PaymentState] = [
        "paid": .paid, "zapłacone": .paid, "zaplacone": .paid,
        "unpaid": .unpaid, "niezapłacone": .unpaid, "niezaplacone": .unpaid,
        "unverified": .unverified,
    ]

    private static let overdueKeywords: Set<String> = [
        "overdue", "przeterminowane", "zaległe", "zalegle",
    ]

    private static let comparisons: [String: InvoiceFilter.AmountComparison] = [
        "over": .greaterThan, "above": .greaterThan, ">": .greaterThan,
        "powyżej": .greaterThan, "powyzej": .greaterThan,
        "under": .lessThan, "below": .lessThan, "<": .lessThan,
        "poniżej": .lessThan, "ponizej": .lessThan,
    ]

    private static let stopwords: Set<String> = [
        "show", "find", "all", "invoices", "invoice", "the", "from", "for",
        "with", "of", "me", "faktury", "faktura", "pokaż", "pokaz", "z", "od",
        "dla",
    ]

    // MARK: - Helpers

    /// Splits on whitespace, keeping quoted phrases as single tokens and
    /// stripping trailing punctuation.
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for character in text {
            if character == "\"" {
                current.append(character)
                if inQuotes {
                    tokens.append(current)
                    current = ""
                }
                inQuotes.toggle()
            } else if character.isWhitespace && !inQuotes {
                if !current.isEmpty { tokens.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.map {
            $0.hasSuffix(",") || $0.hasSuffix(".") || $0.hasSuffix("?")
                ? String($0.dropLast()) : $0
        }
    }

    /// Parses `[CURRENCY] NUMBER` or `NUMBER [CURRENCY]` after a comparison
    /// keyword. Returns the clause and how many tokens were consumed.
    private static func amountClause(
        comparison: InvoiceFilter.AmountComparison,
        following tokens: ArraySlice<String>,
        defaultCurrency: CurrencyCode
    ) -> (InvoiceFilter.AmountClause, Int)? {
        var currency = defaultCurrency
        var consumed = 0
        var iterator = tokens.makeIterator()
        guard var candidate = iterator.next() else { return nil }
        consumed += 1

        let leading = CurrencyCode(rawValue: candidate.uppercased())
        if leading.isWellFormed {
            currency = leading
            guard let next = iterator.next() else { return nil }
            candidate = next
            consumed += 1
        }

        guard let normalized = normalizeAmount(candidate),
              let value = Money(rawAmount: normalized, currency: currency)
        else { return nil }

        if let trailing = iterator.next(),
           CurrencyCode(rawValue: trailing.uppercased()).isWellFormed
        {
            guard let money = Money(
                rawAmount: normalized,
                currency: CurrencyCode(rawValue: trailing.uppercased())
            ) else { return nil }
            return (
                InvoiceFilter.AmountClause(comparison: comparison, value: money),
                consumed + 1
            )
        }
        return (InvoiceFilter.AmountClause(comparison: comparison, value: value), consumed)
    }

    /// Normalizes "10,000" / "10 000" / "10,50" into a canonical decimal string.
    /// ponytail: a comma followed by exactly three digits at the end is treated
    /// as a thousands separator, otherwise as a decimal comma. Ambiguous
    /// mixed-separator inputs fail closed by returning nil.
    static func normalizeAmount(_ input: String) -> String? {
        var text = input.replacingOccurrences(of: " ", with: "")
        if text.contains(",") && text.contains(".") {
            // "1,234.56": commas must be well-formed thousands separators.
            let integerPart = text.prefix(while: { $0 != "." })
            let groups = integerPart.split(separator: ",", omittingEmptySubsequences: false)
            let wellGrouped = groups.count >= 2
                && (1...3).contains(groups[0].count)
                && groups.dropFirst().allSatisfy { $0.count == 3 }
            guard wellGrouped else { return nil }
            text = text.replacingOccurrences(of: ",", with: "")
        } else if let commaIndex = text.lastIndex(of: ",") {
            let fractional = text.distance(from: text.index(after: commaIndex), to: text.endIndex)
            text = fractional == 3 && text.count(where: { $0 == "," }) >= 1
                ? text.replacingOccurrences(of: ",", with: "")
                : text.replacingOccurrences(of: ",", with: ".")
        }
        return Money.isValidAmountString(text) ? text : nil
    }

    /// Date range for "last month" / "last quarter" relative to `today`
    /// (ISO "YYYY-MM-DD"). Returns (issuedAfter, issuedBefore), both inclusive.
    static func dateRange(unit: String, today: String) -> (String, String)? {
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var (year, month) = (parts[0], parts[1])

        func clampedStart(_ y: Int, _ m: Int) -> String {
            String(format: "%04d-%02d-01", y, m)
        }
        func lastDay(_ y: Int, _ m: Int) -> String {
            var components = DateComponents(year: y, month: m + 1, day: 0)
            components.calendar = Calendar(identifier: .gregorian)
            guard let date = components.date else { return clampedStart(y, m) }
            let day = Calendar(identifier: .gregorian).component(.day, from: date)
            return String(format: "%04d-%02d-%02d", y, m, day)
        }

        switch unit {
        case "month", "miesiąc", "miesiac":
            month -= 1
            if month == 0 { month = 12; year -= 1 }
            return (clampedStart(year, month), lastDay(year, month))
        case "quarter", "kwartał", "kwartal":
            let currentQuarter = (month - 1) / 3
            var startMonth = currentQuarter * 3 - 2  // first month of previous quarter
            if startMonth <= 0 { startMonth += 12; year -= 1 }
            return (clampedStart(year, startMonth), lastDay(year, startMonth + 2))
        default:
            return nil
        }
    }
}
