import Foundation
import Testing
import KSeFDomain
import KSeFIntelligence

@Suite struct DeterministicAnomalyScorerTests {
    private let scorer = DeterministicAnomalyScorer()

    @Test func unusualCurrencyFiresWhenAmountDiffersFromOrgDefault() async throws {
        let amount = Money(rawAmount: "100.00", currency: .eur)!
        let subject = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "s1"),
            amount: amount,
            organizationCurrency: .pln
        )
        let assessment = try await scorer.assess(subject)
        #expect(assessment.indicators.contains { $0.kind == .unusualCurrency })
        #expect(assessment.provenance.providerID == DeterministicAnomalyScorer.providerID)
        #expect(assessment.provenance.execution == .deterministic)
        #expect(subject.amount == amount)
    }

    @Test func amountOutlierRequiresHistoryAndMedianBand() async throws {
        let history = [
            Money(rawAmount: "100.00", currency: .pln)!,
            Money(rawAmount: "110.00", currency: .pln)!,
            Money(rawAmount: "90.00", currency: .pln)!,
        ]
        let normal = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "ok"),
            amount: Money(rawAmount: "105.00", currency: .pln),
            recentAmounts: history
        )
        let outlier = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "big"),
            amount: Money(rawAmount: "1000.00", currency: .pln),
            recentAmounts: history
        )
        let normalResult = try await scorer.assess(normal)
        let outlierResult = try await scorer.assess(outlier)
        #expect(!normalResult.indicators.contains { $0.kind == .amountOutlier })
        #expect(outlierResult.indicators.contains { $0.kind == .amountOutlier })
        #expect(outlierResult.score > 0)
    }

    @Test func duplicateRemittanceMatchesExactAndNearPeers() async throws {
        let exact = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "dup"),
            amount: Money(rawAmount: "10.00", currency: .pln),
            remittance: "FV/2026/001 payment for services",
            peerRemittances: ["FV/2026/001 payment for services"]
        )
        let near = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "near"),
            amount: Money(rawAmount: "10.00", currency: .pln),
            remittance: "invoice acme consulting 12345",
            peerRemittances: ["invoice acme consulting 99999"]
        )
        let unique = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "uniq"),
            amount: Money(rawAmount: "10.00", currency: .pln),
            remittance: "totally unique remittance text",
            peerRemittances: ["something else entirely here"]
        )
        #expect(
            try await scorer.assess(exact).indicators.contains { $0.kind == .duplicateRemittance }
        )
        #expect(
            try await scorer.assess(near).indicators.contains { $0.kind == .duplicateRemittance }
        )
        #expect(try await scorer.assess(unique).indicators.isEmpty)
    }

    @Test func scoringNeverMutatesAmountOrCreatesCandidates() async throws {
        let amount = Money(rawAmount: "42.50", currency: .pln)!
        let subject = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "s"),
            amount: amount,
            organizationCurrency: .eur,
            remittance: "duplicate title for services",
            recentAmounts: [
                Money(rawAmount: "10.00", currency: .pln)!,
                Money(rawAmount: "11.00", currency: .pln)!,
                Money(rawAmount: "9.00", currency: .pln)!,
            ],
            peerRemittances: ["duplicate title for services"]
        )
        let before = subject.amount
        let assessment = try await scorer.assess(subject)
        #expect(subject.amount == before)
        #expect(assessment.suggestionID == subject.suggestionID)
        #expect(!assessment.indicators.isEmpty)
        #expect(assessment.indicators.allSatisfy { $0.message.contains("advisory") })
    }
}

@Suite struct AnomalyPolicyAndCoordinatorTests {
    @Test func denyWinsForMasterSwitchOrgPolicyAndToggle() async throws {
        let coordinator = IntelligenceCoordinator()
        let subject = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "s"),
            amount: Money(rawAmount: "100.00", currency: .eur),
            organizationCurrency: .pln
        )

        var disabled = IntelligenceUserSettings.default
        disabled.intelligenceEnabled = false
        let masterOff = try await coordinator.assessAnomalies(
            subject,
            orgPolicy: .onDeviceOnly,
            userSettings: disabled
        )
        #expect(masterOff.indicators.isEmpty)
        #expect(masterOff.provenance.providerID == "policy-denied")

        let orgOff = try await coordinator.assessAnomalies(
            subject,
            orgPolicy: .aiDisabled,
            userSettings: .default
        )
        #expect(orgOff.indicators.isEmpty)

        var toggleOff = IntelligenceUserSettings.default
        toggleOff.anomalyIndicatorsEnabled = false
        let userOff = try await coordinator.assessAnomalies(
            subject,
            orgPolicy: .onDeviceOnly,
            userSettings: toggleOff
        )
        #expect(userOff.indicators.isEmpty)
    }

    @Test func preferDeterministicStillAllowsRuleBasedAnomalies() async throws {
        var settings = IntelligenceUserSettings.default
        settings.preferDeterministicOnly = true
        let coordinator = IntelligenceCoordinator()
        let subject = AnomalySubject(
            suggestionID: SuggestionID(rawValue: "s"),
            amount: Money(rawAmount: "100.00", currency: .eur),
            organizationCurrency: .pln
        )
        let assessment = try await coordinator.assessAnomalies(
            subject,
            orgPolicy: .onDeviceOnly,
            userSettings: settings
        )
        #expect(assessment.indicators.contains { $0.kind == .unusualCurrency })
        #expect(assessment.provenance.providerID == DeterministicAnomalyScorer.providerID)
    }

    @Test func anomalyPathLeavesRankingAmountsUnchanged() async throws {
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
        let coordinator = IntelligenceCoordinator()
        for candidate in candidates {
            _ = try await coordinator.assessAnomalies(
                AnomalySubject(
                    suggestionID: candidate.id,
                    amount: candidate.proposedAmount,
                    organizationCurrency: .eur
                ),
                orgPolicy: .onDeviceOnly,
                userSettings: .default
            )
        }
        let ranked = try await coordinator.rankCandidates(
            candidates,
            context: RankingContext(),
            orgPolicy: .onDeviceOnly,
            userSettings: .default
        )
        try RankingIntegrity.validate(input: candidates, output: ranked)
        #expect(ranked.map(\.id.rawValue) == ["b", "a"])
        #expect(ranked.allSatisfy { $0.candidate.proposedAmount == amount })
    }
}
