import Foundation
import KSeFDomain

/// Template summary from bounded fields only — functional baseline when FM is off.
public struct DeterministicDocumentSummarizer: DocumentSummarizing {
    public static let providerID = "deterministic.summary.v1"

    public init() {}

    public func summarize(_ document: InvoiceSummaryInput) async throws -> GeneratedSummary {
        var parts: [String] = [
            String(localized: "Invoice \(document.invoiceNumber)"),
            document.counterpartyName,
            directionLabel(document.direction),
            String(
                localized: "gross \(document.grossAmount.rawAmount) \(document.grossAmount.currency.rawValue)"
            ),
            String(
                localized: "open \(document.openAmount.rawAmount) \(document.openAmount.currency.rawValue)"
            ),
            String(localized: "payment \(paymentLabel(document.paymentState))"),
            String(localized: "issued \(document.issueDate)"),
        ]
        if let due = document.dueDate {
            parts.append(String(localized: "due \(due)"))
        }
        if let nip = document.counterpartyNIP {
            parts.append(String(localized: "NIP \(nip)"))
        }
        let text = parts.joined(separator: " · ")
        try SummaryGrounding.validate(text: text, against: document)
        return GeneratedSummary(
            text: text,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                execution: .deterministic,
                generatedAt: Date()
            )
        )
    }

    private func directionLabel(_ direction: InvoiceDirection) -> String {
        switch direction {
        case .receivable: String(localized: "Receivable")
        case .payable: String(localized: "Payable")
        case .unknown(let raw): raw
        }
    }

    private func paymentLabel(_ state: PaymentState) -> String {
        switch state {
        case .unverified: String(localized: "Unverified")
        case .unpaid: String(localized: "Unpaid")
        case .partiallyPaid: String(localized: "Partially paid")
        case .paid: String(localized: "Paid")
        case .overpaid: String(localized: "Overpaid")
        case .unknown(let raw): raw
        }
    }
}
