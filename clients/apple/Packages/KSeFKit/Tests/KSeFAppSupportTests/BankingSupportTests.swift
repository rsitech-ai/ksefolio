import Foundation
import Testing

@testable import KSeFAppSupport
import KSeFAPI
import KSeFDomain

@Suite struct BankingSupportTests {
    @Test func formatHintFromFileName() {
        #expect(AppEnvironment.formatHint(forFileName: "stmt.xml") == "camt.053")
        #expect(AppEnvironment.formatHint(forFileName: "MT940.STA") == "mt940")
        #expect(AppEnvironment.formatHint(forFileName: "export.csv") == "csv")
        #expect(AppEnvironment.formatHint(forFileName: "unknown.bin") == "camt.053")
    }

    @Test func versionConflictCodesAreRecognized() {
        let openAPI = ProblemDetails(
            type: "t", title: "t", status: 409, code: "resource.versionConflict"
        )
        let server = ProblemDetails(
            type: "t", title: "t", status: 409, code: "RESOURCE_VERSION_CONFLICT"
        )
        let other = ProblemDetails(
            type: "t", title: "t", status: 409, code: "other"
        )
        #expect(APIError.problem(openAPI).isVersionConflict)
        #expect(APIError.problem(server).isVersionConflict)
        #expect(!APIError.problem(other).isVersionConflict)
        #expect(!APIError.invalidResponse.isVersionConflict)
    }

    @Test func fxMismatchProblemCodeIsRecognized() {
        let problem = ProblemDetails(
            type: "about:blank",
            title: "fxMismatch",
            status: 422,
            code: "fxMismatch",
            detail: "Bank currency EUR does not match invoice currency PLN; allocation requires matching currencies (no FX conversion)"
        )
        #expect(problem.isFxMismatch)
        #expect(!ProblemDetails(
            type: "t", title: "t", status: 400, code: "invalidRequest"
        ).isFxMismatch)
    }

    @Test func problemCodesMarkSecureWipe() {
        for code in ["sessionRevoked", "deviceRevoked", "organizationRemoved"] {
            let problem = ProblemDetails(
                type: "about:blank", title: code, status: 401, code: code
            )
            #expect(problem.requiresSecureWipe)
        }
        let other = ProblemDetails(
            type: "about:blank", title: "notAuthorized", status: 403, code: "notAuthorized"
        )
        #expect(!other.requiresSecureWipe)
    }

    @Test func manualSettlementDraftAcceptsDecimalOnly() {
        var draft = ManualSettlementDraft(amountText: "12.34", method: .cash)
        guard case .success = draft.validatedMoney(currency: .pln) else {
            Issue.record("expected success for 12.34"); return
        }
        draft.amountText = "12,34"
        guard case .failure = draft.validatedMoney(currency: .pln) else {
            Issue.record("expected failure for comma amount"); return
        }
        draft.amountText = "0"
        guard case .failure = draft.validatedMoney(currency: .pln) else {
            Issue.record("expected failure for zero"); return
        }
        draft = ManualSettlementDraft(amountText: "1.00", method: .other, note: "")
        guard case .failure = draft.validatedMoney(currency: .pln) else {
            Issue.record("expected failure for other without note"); return
        }
        draft.note = "adjustment"
        guard case .success = draft.validatedMoney(currency: .pln) else {
            Issue.record("expected success with note"); return
        }
    }

    @Test func splitAllocationDraftConservesAndRejectsOverAllocation() {
        guard
            let available = Money(rawAmount: "100.00", currency: .pln),
            let openA = Money(rawAmount: "60.00", currency: .pln),
            let openB = Money(rawAmount: "50.00", currency: .pln)
        else {
            Issue.record("money fixtures"); return
        }
        let invA = InvoiceID(rawValue: "a")
        let invB = InvoiceID(rawValue: "b")
        let open: [InvoiceID: (open: Money, version: String)] = [
            invA: (openA, "1"),
            invB: (openB, "1"),
        ]

        var draft = SplitAllocationDraft(lines: [
            .init(invoiceID: invA, amountText: "60.00"),
            .init(invoiceID: invB, amountText: "40.00"),
        ])
        guard case .success(let lines) = draft.validated(available: available, openByInvoice: open)
        else {
            Issue.record("expected conservation success"); return
        }
        #expect(lines.count == 2)

        draft.lines[1].amountText = "50.00"
        guard case .failure(.exceedsAvailable) = draft.validated(
            available: available, openByInvoice: open
        ) else {
            Issue.record("expected over-allocation rejection"); return
        }

        draft.lines[1].amountText = "30.00"
        guard case .failure(.doesNotConserve) = draft.validated(
            available: available, openByInvoice: open
        ) else {
            Issue.record("expected under-allocation rejection"); return
        }

        draft.lines[1].amountText = "12,34"
        guard case .failure(.invalidAmount) = draft.validated(
            available: available, openByInvoice: open
        ) else {
            Issue.record("expected comma amount rejection"); return
        }
    }

    @Test func splitAllocationDraftAllowsPartialInvoiceOpen() {
        guard
            let available = Money(rawAmount: "100.00", currency: .pln),
            let openA = Money(rawAmount: "80.00", currency: .pln),
            let openB = Money(rawAmount: "80.00", currency: .pln)
        else {
            Issue.record("money fixtures"); return
        }
        let invA = InvoiceID(rawValue: "a")
        let invB = InvoiceID(rawValue: "b")
        let open: [InvoiceID: (open: Money, version: String)] = [
            invA: (openA, "1"),
            invB: (openB, "1"),
        ]
        // 40 + 60 = 100 available; both invoices stay partially paid (open 40 remaining each).
        let draft = SplitAllocationDraft(lines: [
            .init(invoiceID: invA, amountText: "40.00"),
            .init(invoiceID: invB, amountText: "60.00"),
        ])
        guard case .success(let lines) = draft.validated(available: available, openByInvoice: open)
        else {
            Issue.record("expected partial-open success"); return
        }
        #expect(lines[0].amount.rawAmount == "40.00")
        #expect(lines[1].amount.rawAmount == "60.00")
    }

    @Test func partialAllocationAmountDraftCapsAtMax() {
        guard let max = Money(rawAmount: "50.00", currency: .pln) else {
            Issue.record("money fixture"); return
        }
        var draft = PartialAllocationAmountDraft(defaultingTo: max)
        guard case .success(let full) = draft.validated(max: max) else {
            Issue.record("expected default max success"); return
        }
        #expect(full.rawAmount == "50.00")

        draft.amountText = "40.00"
        guard case .success(let partial) = draft.validated(max: max) else {
            Issue.record("expected partial success"); return
        }
        #expect(partial.rawAmount == "40.00")

        draft.amountText = "50.01"
        guard case .failure(.exceedsMax) = draft.validated(max: max) else {
            Issue.record("expected exceedsMax"); return
        }
        draft.amountText = "0"
        guard case .failure(.nonPositiveAmount) = draft.validated(max: max) else {
            Issue.record("expected nonPositive"); return
        }
    }

    @Test func combineAllocationDraftAllowsPartialInvoiceWhenTotalUnderOpen() {
        guard
            let open = Money(rawAmount: "200.00", currency: .pln),
            let a = Money(rawAmount: "40.00", currency: .pln),
            let b = Money(rawAmount: "60.00", currency: .pln)
        else {
            Issue.record("money fixtures"); return
        }
        let idA = BankTransactionID(rawValue: "ba")
        let idB = BankTransactionID(rawValue: "bb")
        let banks: [BankTransactionID: BankTransactionSummary] = [
            idA: BankTransactionSummary(
                id: idA,
                organizationID: OrganizationID(rawValue: "o"),
                bookingDate: "2026-07-01",
                amount: a,
                availableAmount: a,
                credit: true,
                remittance: nil,
                counterpartyName: nil,
                resourceVersion: "1"
            ),
            idB: BankTransactionSummary(
                id: idB,
                organizationID: OrganizationID(rawValue: "o"),
                bookingDate: "2026-07-02",
                amount: b,
                availableAmount: b,
                credit: true,
                remittance: nil,
                counterpartyName: nil,
                resourceVersion: "1"
            ),
        ]
        let draft = CombineAllocationDraft(selectedIDs: [idA, idB])
        guard case .success(let validated) = draft.validated(
            open: open,
            expectedInvoiceResourceVersion: "3",
            banksByID: banks
        ) else {
            Issue.record("expected under-open combine success"); return
        }
        #expect(validated.sources.count == 2)
        let total = validated.sources.reduce(Decimal.zero) { $0 + $1.amount.decimalValue }
        #expect(total == Decimal(string: "100.00"))
        #expect(total < open.decimalValue)
    }

    @Test func combineAllocationDraftRejectsCreditNoteOpen() {
        guard let open = Money(rawAmount: "-20.00", currency: .pln) else {
            Issue.record("money fixtures"); return
        }
        let draft = CombineAllocationDraft(selectedIDs: [
            BankTransactionID(rawValue: "ba"),
            BankTransactionID(rawValue: "bb"),
        ])
        guard case .failure(.exceedsOpen) = draft.validated(
            open: open,
            expectedInvoiceResourceVersion: "1",
            banksByID: [:]
        ) else {
            Issue.record("expected credit-note open rejection"); return
        }
    }

    @Test func classifyBankTransactionDraftRequiresNoteForOther() {
        var draft = ClassifyBankTransactionDraft(reason: .duplicate)
        guard case .success(let wire) = draft.validated() else {
            Issue.record("expected duplicate success"); return
        }
        #expect(wire.reason == "duplicate")
        #expect(wire.note == nil)
        draft.reason = .other
        draft.note = ""
        guard case .failure(let err) = draft.validated() else {
            Issue.record("expected noteRequiredForOther"); return
        }
        #expect(err == .noteRequiredForOther)
        #expect(err.description == "Add a note when reason is Other.")
        #expect(ClassifyBankTransactionDraft.Reason.duplicate.label == "Duplicate")
        #expect(ClassifyBankTransactionDraft.Reason.irrelevant.label == "Irrelevant")
        #expect(ClassifyBankTransactionDraft.Reason.other.label == "Other")
        draft.note = "internal transfer"
        guard case .success(let other) = draft.validated() else {
            Issue.record("expected other with note"); return
        }
        #expect(other.reason == "other")
        #expect(other.note == "internal transfer")
    }

    @Test func splitCombineClosedValidationDescriptionsAreCatalogKeys() {
        #expect(SplitAllocationDraft.ValidationError.needTwoLines.description
            == "Add at least two invoice lines.")
        #expect(SplitAllocationDraft.ValidationError.missingInvoice.description
            == "Choose an invoice for every line.")
        #expect(SplitAllocationDraft.ValidationError.doesNotConserve.description
            == "Line amounts must sum exactly to available.")
        #expect(CombineAllocationDraft.ValidationError.needTwoSources.description
            == "Select at least two unmatched bank transactions.")
        #expect(CombineAllocationDraft.ValidationError.currencyMismatch.description
            == "Bank currency must match the invoice.")
    }

    @Test func splitAllocationDraftRequiresOverpaymentConsent() {
        guard
            let available = Money(rawAmount: "100.00", currency: .pln),
            let openA = Money(rawAmount: "40.00", currency: .pln),
            let openB = Money(rawAmount: "40.00", currency: .pln)
        else { Issue.record("money"); return }
        let invA = InvoiceID(rawValue: "a"); let invB = InvoiceID(rawValue: "b")
        let open: [InvoiceID: (open: Money, version: String)] = [invA: (openA, "1"), invB: (openB, "1")]
        let draft = SplitAllocationDraft(lines: [
            .init(invoiceID: invA, amountText: "60.00"),
            .init(invoiceID: invB, amountText: "40.00"),
        ])
        guard case .failure(.needsOverpaymentConsent) = draft.validated(available: available, openByInvoice: open) else {
            Issue.record("expected consent"); return
        }
        guard case .success(let lines) = draft.validated(available: available, openByInvoice: open, allowOverpayment: true) else {
            Issue.record("expected allow"); return
        }
        #expect(lines[0].allowOverpayment)
        #expect(lines[0].excess == Decimal(string: "20")!)
    }
}
