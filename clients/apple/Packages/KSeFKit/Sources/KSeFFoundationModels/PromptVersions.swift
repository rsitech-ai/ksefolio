import Foundation

/// Versioned instructions. Bump when prompt semantics change.
public enum PromptVersions: Sendable {
    public static let search = "fm.search.v1"
    public static let summary = "fm.summary.v2"

    public static let searchInstructions = """
    Map the user request to invoice filter fields only.
    Use only these enums: direction payable|receivable; dueState notDue|dueSoon|overdue;
    paymentStates unverified|unpaid|partiallyPaid|paid|overpaid;
    amountComparison greaterThan|lessThan.
    Amounts must be canonical decimals like 10000 or 10.50 with ISO currency.
    Dates must be YYYY-MM-DD. Never invent identifiers. Put unsupported asks in unsupportedClauses.
    """

    public static let summaryInstructions = """
    Summarize the invoice using only the supplied fields.
    Do not invent amounts, parties, dates, or payment states.
    Keep the summary to two short sentences.
    Write the summary in Polish when the user language code is pl; otherwise English.
    """
}
