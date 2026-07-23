import Foundation
import Testing

@testable import KSeFIntelligence
import KSeFDomain

@Suite struct DeterministicSearchInterpreterTests {
    let interpreter = DeterministicSearchInterpreter()
    let context = SearchContext(today: "2026-07-21")

    @Test func specExampleQuery() async throws {
        let result = try await interpreter.interpret(
            "Show overdue incoming invoices over PLN 10,000 from the last quarter",
            context: context
        )
        let filter = result.filter
        #expect(filter.direction == .payable)
        #expect(filter.dueState == .overdue)
        #expect(filter.amount?.comparison == .greaterThan)
        #expect(filter.amount?.value.rawAmount == "10000")
        #expect(filter.amount?.value.currency == .pln)
        #expect(filter.issuedAfter == "2026-04-01")
        #expect(filter.issuedBefore == "2026-06-30")
        #expect(filter.unsupportedClauses.isEmpty)
        #expect(result.provenance.execution == .deterministic)
    }

    @Test func exactIdentifiersAreRecognized() async throws {
        let ksef = "5260250274-20260615-0123456789AB-CD"
        let result = try await interpreter.interpret(ksef, context: context)
        #expect(result.filter.ksefNumber == ksef)

        let byNIP = try await interpreter.interpret("5260250274", context: context)
        #expect(byNIP.filter.counterpartyNIP == "5260250274")
    }

    @Test func ibanIsSurfacedAsUnsupported() async throws {
        let result = try await interpreter.interpret(
            "PL61109010140000071219812874", context: context
        )
        #expect(result.filter.unsupportedClauses.count == 1)
        #expect(result.filter.counterpartyText == nil)
    }

    @Test func quotedCounterpartyAndPolishKeywords() async throws {
        let result = try await interpreter.interpret(
            "niezapłacone faktury \"Testowa Firma\" powyżej 500 EUR",
            context: context
        )
        #expect(result.filter.paymentStates == [.unpaid])
        #expect(result.filter.counterpartyText == "Testowa Firma")
        #expect(result.filter.amount?.value.currency == .eur)
        #expect(result.filter.amount?.value.rawAmount == "500")
    }

    @Test func leftoverTextBecomesCounterpartySearch() async throws {
        let result = try await interpreter.interpret(
            "invoices from Acme Widgets", context: context
        )
        #expect(result.filter.counterpartyText == "Acme Widgets")
    }

    @Test func lastMonthAcrossYearBoundary() {
        let range = DeterministicSearchInterpreter.dateRange(
            unit: "month", today: "2026-01-10"
        )
        #expect(range?.0 == "2025-12-01")
        #expect(range?.1 == "2025-12-31")
    }

    @Test(arguments: [
        ("10,000", "10000"),
        ("10 000", "10000"),
        ("10,50", "10.50"),
        ("1,234.56", "1234.56"),
        ("500", "500"),
    ])
    func amountNormalization(_ input: String, _ expected: String) {
        #expect(DeterministicSearchInterpreter.normalizeAmount(input) == expected)
    }

    @Test func garbageAmountFailsClosed() {
        #expect(DeterministicSearchInterpreter.normalizeAmount("12,34,5.6") == nil)
    }
}

@Suite struct DeterministicExplanationRendererTests {
    let renderer = DeterministicExplanationRenderer()

    @Test func rendersOnlyProvidedEvidence() async throws {
        let evidence = DeterministicEvidence(items: [
            "invoice number exact match",
            "currency exact match",
            "amount equals open balance",
        ])
        let explanation = try await renderer.render(evidence)
        #expect(explanation.text == "Suggested because: invoice number exact match; currency exact match; and amount equals open balance.")
        // Golden rule: every word of substance comes from the evidence set.
        for item in evidence.items {
            #expect(explanation.text.contains(item))
        }
    }

    @Test func emptyEvidenceIsRejected() async {
        await #expect(throws: IntelligenceError.self) {
            _ = try await renderer.render(DeterministicEvidence(items: []))
        }
    }
}
