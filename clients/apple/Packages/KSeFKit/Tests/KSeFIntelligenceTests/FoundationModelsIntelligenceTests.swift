import Foundation
import Testing
import KSeFDomain
@testable import KSeFIntelligence
import KSeFFoundationModels
import KSeFCoreML

@Suite struct InvoiceFilterValidationTests {
    @Test func rejectsInventedAmountShapes() throws {
        let draft = InvoiceFilterDraft(
            amountComparison: "greaterThan",
            amountValue: "12,34,5.6",
            amountCurrency: "PLN"
        )
        #expect(throws: IntelligenceError.self) {
            try InvoiceFilterValidator.validated(draft)
        }
    }

    @Test func rejectsInvalidNIP() throws {
        let draft = InvoiceFilterDraft(counterpartyNIP: "123")
        #expect(throws: IntelligenceError.self) {
            try InvoiceFilterValidator.validated(draft)
        }
    }

    @Test func rejectsUnknownDirection() throws {
        let draft = InvoiceFilterDraft(direction: "sideways")
        #expect(throws: IntelligenceError.self) {
            try InvoiceFilterValidator.validated(draft)
        }
    }

    @Test func acceptsBoundedDraft() throws {
        let draft = InvoiceFilterDraft(
            direction: "payable",
            dueState: "overdue",
            amountComparison: "greaterThan",
            amountValue: "10000",
            amountCurrency: "PLN",
            issuedAfter: "2026-04-01",
            issuedBefore: "2026-06-30"
        )
        let filter = try InvoiceFilterValidator.validated(draft)
        #expect(filter.direction == .payable)
        #expect(filter.dueState == .overdue)
        #expect(filter.amount?.value.rawAmount == "10000")
    }
}

@Suite struct SummaryGroundingTests {
    let input = InvoiceSummaryInput(
        invoiceNumber: "FV/1",
        counterpartyName: "Acme",
        issueDate: "2026-06-01",
        dueDate: "2026-07-01",
        grossAmount: Money(rawAmount: "100.50", currency: .pln)!,
        openAmount: Money(rawAmount: "40.00", currency: .pln)!,
        paymentState: .partiallyPaid,
        direction: .payable
    )

    @Test func rejectsInventedFractionalAmount() {
        #expect(throws: IntelligenceError.self) {
            try SummaryGrounding.validate(
                text: "Counterparty owes 99999.99 PLN somehow.",
                against: input
            )
        }
    }

    @Test func acceptsGroundedAmounts() throws {
        try SummaryGrounding.validate(
            text: "Gross 100.50 PLN with 40.00 PLN still open.",
            against: input
        )
    }
}

/// Stub FM search that returns an invalid draft — validation must fail closed.
struct StubInvalidSearchSession: GuidedSearchSession {
    func generateDraft(
        from text: String,
        context: SearchContext
    ) async throws -> InvoiceFilterDraft {
        InvoiceFilterDraft(
            amountComparison: "greaterThan",
            amountValue: "not-a-number",
            amountCurrency: "PLN"
        )
    }
}

struct StubThrowingSearch: SearchInterpreting {
    func interpret(
        _ text: String,
        context: SearchContext
    ) async throws -> InterpretedSearch {
        throw IntelligenceError.invalidModelOutput(reason: "stub boom")
    }
}

@Suite struct FoundationSearchFailClosedTests {
    @Test func stubProviderValidationFailsClosed() async {
        let interpreter = FoundationSearchInterpreter(session: StubInvalidSearchSession())
        await #expect(throws: IntelligenceError.self) {
            try await interpreter.interpret(
                "over PLN garbage",
                context: SearchContext(today: "2026-07-21")
            )
        }
    }
}

@Suite struct IntelligenceCoordinatorTests {
    @Test func fallsBackToDeterministicWhenFoundationFails() async throws {
        let coordinator = IntelligenceCoordinator(
            foundationSearch: StubThrowingSearch(),
            foundationModelsAvailable: { true }
        )
        let result = try await coordinator.interpret(
            "overdue incoming over PLN 10,000 from the last quarter",
            context: SearchContext(today: "2026-07-21"),
            orgPolicy: .onDeviceOnly,
            userSettings: .default
        )
        #expect(result.provenance.execution == .deterministic)
        #expect(result.filter.dueState == .overdue)
        #expect(result.filter.direction == .payable)
    }

    @Test func aiDisabledSkipsFoundationModels() async throws {
        let coordinator = IntelligenceCoordinator(
            foundationSearch: StubThrowingSearch(),
            foundationModelsAvailable: { true }
        )
        // If FM were consulted, StubThrowingSearch would throw before fallback —
        // with aiDisabled, deterministic runs directly.
        var settings = IntelligenceUserSettings.default
        settings.intelligenceEnabled = false
        let result = try await coordinator.interpret(
            "paid invoices",
            context: SearchContext(today: "2026-07-21"),
            orgPolicy: .aiDisabled,
            userSettings: settings
        )
        #expect(result.provenance.providerID == DeterministicSearchInterpreter.providerID)
    }

    @Test func privateCloudComputeDefaultsOff() {
        #expect(IntelligenceUserSettings.default.allowPrivateCloudCompute == false)
        #expect(
            IntelligenceUserSettings.default.allowsPrivateCloudCompute(
                orgPolicy: .onDeviceOnly
            ) == false
        )
        #expect(
            IntelligenceUserSettings.default.allowsPrivateCloudCompute(
                orgPolicy: .managedNetworkProviderAllowed
            ) == false
        )
    }

    @Test func coreMLRankingFallsBackWhenProviderThrows() async throws {
        struct ThrowingReranker: CandidateReranking {
            func rank(
                _ candidates: [ReviewCandidate],
                context: RankingContext
            ) async throws -> [RankedCandidate] {
                throw IntelligenceError.providerUnavailable
            }
        }
        let amount = Money(rawAmount: "10.00", currency: .pln)!
        let candidates = [
            ReviewCandidate(
                id: SuggestionID(rawValue: "a"),
                invoiceID: InvoiceID(rawValue: "i1"),
                bankTransactionID: BankTransactionID(rawValue: "t1"),
                confidence: 10,
                proposedAmount: amount
            ),
            ReviewCandidate(
                id: SuggestionID(rawValue: "b"),
                invoiceID: InvoiceID(rawValue: "i2"),
                bankTransactionID: BankTransactionID(rawValue: "t2"),
                confidence: 80,
                proposedAmount: amount
            ),
        ]
        let coordinator = IntelligenceCoordinator(
            coreMLReranker: ThrowingReranker(),
            coreMLAvailable: { true }
        )
        let ranked = try await coordinator.rankCandidates(
            candidates,
            context: RankingContext(),
            orgPolicy: .onDeviceOnly,
            userSettings: .default
        )
        #expect(ranked.map(\.id.rawValue) == ["b", "a"])
        #expect(ranked.allSatisfy { $0.provenance.providerID == DeterministicCandidateReranker.providerID })
    }

    @Test func coreMLDisabledUsesDeterministicRanking() async throws {
        let candidates = [
            ReviewCandidate(
                id: SuggestionID(rawValue: "x"),
                invoiceID: InvoiceID(rawValue: "i"),
                bankTransactionID: BankTransactionID(rawValue: "t"),
                confidence: 50
            ),
        ]
        var settings = IntelligenceUserSettings.default
        settings.intelligenceEnabled = false
        let coordinator = IntelligenceCoordinator(
            coreMLReranker: try? CoreMLCandidateReranker.bundledVerified(),
            coreMLAvailable: { true }
        )
        let ranked = try await coordinator.rankCandidates(
            candidates,
            context: RankingContext(),
            orgPolicy: .aiDisabled,
            userSettings: settings
        )
        #expect(ranked.first?.provenance.execution == .deterministic)
    }
}

@Suite struct FoundationModelsAvailabilityTests {
    @Test func compileTimeFlagIsStable() {
        // On macOS 26 CI with Apple SDKs this is true; the important contract is
        // that the symbol exists and does not crash unsupported hosts.
        _ = FoundationModelsAvailability.isCompileTimeAvailable
        _ = FoundationModelsAvailability.isRuntimeAvailable()
    }

    @Test func liveInterpretIsGated() async throws {
        // Live Apple Intelligence is opt-in so parallel CI stays deterministic.
        // Set KSEFOLIO_FM_LIVE=1 on a supported Mac to exercise the real model.
        guard ProcessInfo.processInfo.environment["KSEFOLIO_FM_LIVE"] == "1",
              FoundationModelsAvailability.isRuntimeAvailable()
        else { return }
        let interpreter = FoundationSearchInterpreter()
        let result = try await interpreter.interpret(
            "overdue payable invoices over PLN 1000",
            context: SearchContext(today: "2026-07-21")
        )
        #expect(result.provenance.providerID == FoundationSearchInterpreter.providerID)
        #expect(result.provenance.execution == .onDevice)
    }
}

@Suite struct DeterministicDocumentSummarizerTests {
    @Test func templateSummaryStaysGrounded() async throws {
        let summarizer = DeterministicDocumentSummarizer()
        let input = InvoiceSummaryInput(
            invoiceNumber: "FV/9",
            counterpartyName: "Beta",
            issueDate: "2026-01-15",
            grossAmount: Money(rawAmount: "12.00", currency: .pln)!,
            openAmount: Money(rawAmount: "12.00", currency: .pln)!,
            paymentState: .unpaid,
            direction: .receivable
        )
        let summary = try await summarizer.summarize(input)
        #expect(summary.text.contains("12.00"))
        #expect(summary.provenance.execution == .deterministic)
    }
}
