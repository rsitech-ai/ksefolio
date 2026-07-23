import Foundation
import KSeFIntelligence

#if canImport(FoundationModels)
import FoundationModels

// ponytail: @Generable schemas track Xcode 26 FoundationModels; wrap with canImport
// so toolchains without the module still compile KSeFKit via stubs below.

@Generable
struct GuidedInvoiceFilter: Sendable {
    @Guide(description: "payable, receivable, or omit")
    var direction: String?
    @Guide(description: "payment state enums")
    var paymentStates: [String]
    @Guide(description: "notDue, dueSoon, overdue, or omit")
    var dueState: String?
    @Guide(description: "greaterThan or lessThan, or omit")
    var amountComparison: String?
    @Guide(description: "canonical decimal amount string")
    var amountValue: String?
    @Guide(description: "ISO 4217 currency")
    var amountCurrency: String?
    @Guide(description: "counterparty name fragment")
    var counterpartyText: String?
    @Guide(description: "10-digit NIP when present")
    var counterpartyNIP: String?
    @Guide(description: "KSeF reference when present")
    var ksefNumber: String?
    @Guide(description: "invoice number when present")
    var invoiceNumber: String?
    @Guide(description: "inclusive issuedAfter YYYY-MM-DD")
    var issuedAfter: String?
    @Guide(description: "inclusive issuedBefore YYYY-MM-DD")
    var issuedBefore: String?
    @Guide(description: "requests that cannot be expressed as filter fields")
    var unsupportedClauses: [String]
}

@Generable
struct GuidedInvoiceSummary: Sendable {
    @Guide(description: "Two short sentences using only supplied facts")
    var text: String
}

extension GuidedInvoiceFilter {
    func draft() -> InvoiceFilterDraft {
        InvoiceFilterDraft(
            direction: direction,
            paymentStates: paymentStates,
            dueState: dueState,
            amountComparison: amountComparison,
            amountValue: amountValue,
            amountCurrency: amountCurrency,
            counterpartyText: counterpartyText,
            counterpartyNIP: counterpartyNIP,
            ksefNumber: ksefNumber,
            invoiceNumber: invoiceNumber,
            issuedAfter: issuedAfter,
            issuedBefore: issuedBefore,
            unsupportedClauses: unsupportedClauses
        )
    }
}
#endif
