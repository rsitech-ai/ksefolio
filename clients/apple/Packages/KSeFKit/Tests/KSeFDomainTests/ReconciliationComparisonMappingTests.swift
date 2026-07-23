import Foundation
import Testing
import KSeFDomain

@Suite struct ReconciliationComparisonMappingTests {
    @Test func mapsEvidenceChipsWithClosedLabels() {
        let suggestion = sampleSuggestion(features: [
            FeatureContribution(code: "EXACT_INVOICE_NUMBER", points: 60),
            FeatureContribution(code: "EXACT_OPEN_AMOUNT", points: 30),
            FeatureContribution(code: "CUSTOM_SERVER_CODE", points: 5),
        ])

        let model = ReconciliationComparisonMapping.make(
            suggestion: suggestion,
            bank: nil,
            invoice: nil
        )

        #expect(model.evidenceChips.map(\.label) == [
            "Invoice number match",
            "Exact open amount",
            "CUSTOM_SERVER_CODE",
        ])
        #expect(model.evidenceChips.map(\.points) == [60, 30, 5])
        #expect(model.confidence == 95)
        #expect(model.proposedAmountText == "100.00 PLN")
    }

    @Test func sidePanelsUseCachedBankAndInvoice() {
        let bank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            bookingDate: "2026-07-01",
            amount: Money(rawAmount: "100.00", currency: .pln)!,
            credit: true,
            remittance: "FV/2026/0001",
            counterpartyName: "Acme",
            resourceVersion: "b1"
        )
        let invoice = InvoiceSummary(
            id: InvoiceID(rawValue: "inv-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            direction: .receivable,
            counterpartyName: "Acme Sp. z o.o.",
            counterpartyNIP: "5250000000",
            invoiceNumber: "FV/2026/0001",
            ksefNumber: "KSEF-1",
            issueDate: "2026-06-15",
            dueDate: "2026-07-15",
            grossAmount: Money(rawAmount: "123.00", currency: .pln)!,
            openAmount: Money(rawAmount: "100.00", currency: .pln)!,
            paymentState: .partiallyPaid,
            resourceVersion: "i1"
        )

        let model = ReconciliationComparisonMapping.make(
            suggestion: sampleSuggestion(),
            bank: bank,
            invoice: invoice
        )

        #expect(model.bankAvailable)
        #expect(model.invoiceAvailable)
        #expect(model.bankLines.contains { $0.label == "Amount" && $0.value == "100.00 PLN" })
        #expect(model.bankLines.contains { $0.label == "Available" && $0.value == "100.00 PLN" })
        #expect(model.bankLines.contains { $0.label == "Remittance" && $0.value == "FV/2026/0001" })
        #expect(model.invoiceLines.contains { $0.label == "Number" && $0.value == "FV/2026/0001" })
        #expect(model.invoiceLines.contains { $0.label == "Open" && $0.value == "100.00 PLN" })
        #expect(model.invoiceLines.contains { $0.label == "KSeF" && $0.value == "KSEF-1" })
    }

    @Test func bankPanelSurfacesUnmatchedRemainderWhenPartiallyAllocated() {
        let bank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            bookingDate: "2026-07-01",
            amount: Money(rawAmount: "123.45", currency: .pln)!,
            availableAmount: Money(rawAmount: "23.45", currency: .pln)!,
            credit: true,
            remittance: nil,
            counterpartyName: "Acme",
            resourceVersion: "b2"
        )
        let model = ReconciliationComparisonMapping.make(
            suggestion: sampleSuggestion(),
            bank: bank,
            invoice: nil
        )
        #expect(model.bankLines.contains {
            $0.label == "Unmatched remainder" && $0.value == "100.00 PLN"
        })
    }

    @Test func overpaymentBankRemainderWhenAvailableExceedsOpen() {
        let bank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            bookingDate: "2026-07-01",
            amount: Money(rawAmount: "123.45", currency: .pln)!,
            availableAmount: Money(rawAmount: "123.45", currency: .pln)!,
            credit: true,
            remittance: nil,
            counterpartyName: "Acme",
            resourceVersion: "b1"
        )
        let invoice = InvoiceSummary(
            id: InvoiceID(rawValue: "inv-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            direction: .receivable,
            counterpartyName: "Acme",
            counterpartyNIP: nil,
            invoiceNumber: "FV/2026/0001",
            ksefNumber: nil,
            issueDate: "2026-06-15",
            dueDate: nil,
            grossAmount: Money(rawAmount: "100.00", currency: .pln)!,
            openAmount: Money(rawAmount: "100.00", currency: .pln)!,
            paymentState: .unpaid,
            resourceVersion: "i1"
        )
        let rem = ReconciliationComparisonMapping.overpaymentBankRemainder(
            bank: bank,
            invoice: invoice
        )
        #expect(rem?.rawAmount == "23.45")
        #expect(
            ReconciliationComparisonMapping.overpaymentBankRemainder(bank: bank, invoice: nil)
                == nil
        )
    }

    @Test func missingCacheShowsUnavailableStatus() {
        let model = ReconciliationComparisonMapping.make(
            suggestion: sampleSuggestion(),
            bank: nil,
            invoice: nil
        )

        #expect(!model.bankAvailable)
        #expect(!model.invoiceAvailable)
        #expect(model.bankLines.contains { $0.label == "Status" && $0.value == "Not in local cache" })
        #expect(model.invoiceLines.contains { $0.label == "ID" && $0.value == "inv-1" })
    }

    @Test func knownFeatureCodesHaveStableLabels() {
        #expect(
            ReconciliationComparisonMapping.evidenceLabel(forCode: "EXACT_KSEF_NUMBER")
                == "KSeF number match"
        )
        #expect(
            ReconciliationComparisonMapping.evidenceLabel(forCode: "PARTIAL_OPEN_AMOUNT")
                == "Partial open amount"
        )
        #expect(
            ReconciliationComparisonMapping.evidenceLabel(forCode: "EXACT_NIP") == "NIP match"
        )
        #expect(
            ReconciliationComparisonMapping.evidenceLabel(forCode: "FX_MISMATCH")
                == "Currency mismatch (FX)"
        )
    }

    @Test func fxMismatchFeatureBlocksConfirm() {
        let suggestion = sampleSuggestion(features: [
            FeatureContribution(code: "EXACT_INVOICE_NUMBER", points: 60),
            FeatureContribution(code: "FX_MISMATCH", points: 0),
        ])
        let model = ReconciliationComparisonMapping.make(
            suggestion: suggestion,
            bank: nil,
            invoice: nil
        )
        #expect(model.fxMismatchBlocked)
        #expect(model.fxMismatchSummary?.contains("no FX conversion") == true)
        #expect(model.evidenceChips.contains { $0.code == "FX_MISMATCH" })
    }

    @Test func cachedCurrencyMismatchBlocksConfirm() {
        let bank = BankTransactionSummary(
            id: BankTransactionID(rawValue: "btx-eur"),
            organizationID: OrganizationID(rawValue: "org-1"),
            bookingDate: "2026-07-01",
            amount: Money(rawAmount: "100.00", currency: .eur)!,
            credit: true,
            resourceVersion: "b1"
        )
        let invoice = InvoiceSummary(
            id: InvoiceID(rawValue: "inv-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            direction: .receivable,
            counterpartyName: "Acme",
            counterpartyNIP: nil,
            invoiceNumber: "FV/1",
            ksefNumber: nil,
            issueDate: "2026-06-15",
            dueDate: nil,
            grossAmount: Money(rawAmount: "100.00", currency: .pln)!,
            openAmount: Money(rawAmount: "100.00", currency: .pln)!,
            paymentState: .unpaid,
            resourceVersion: "i1"
        )
        let model = ReconciliationComparisonMapping.make(
            suggestion: sampleSuggestion(),
            bank: bank,
            invoice: invoice
        )
        #expect(model.fxMismatchBlocked)
        #expect(model.fxMismatchSummary?.contains("EUR") == true)
        #expect(model.fxMismatchSummary?.contains("PLN") == true)
    }

    private func sampleSuggestion(
        features: [FeatureContribution] = [
            FeatureContribution(code: "EXACT_OPEN_AMOUNT", points: 30),
        ]
    ) -> ReconciliationSuggestion {
        ReconciliationSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            organizationID: OrganizationID(rawValue: "org-1"),
            bankTransactionID: BankTransactionID(rawValue: "btx-1"),
            invoiceID: InvoiceID(rawValue: "inv-1"),
            confidence: features.map(\.points).reduce(0, +),
            engineVersion: "v1",
            features: features,
            proposedAmount: Money(rawAmount: "100.00", currency: .pln),
            resourceVersion: "s1"
        )
    }
}
