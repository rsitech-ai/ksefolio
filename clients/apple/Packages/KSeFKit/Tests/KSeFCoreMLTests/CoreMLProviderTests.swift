import Foundation
import Testing
import KSeFCoreML
import KSeFDomain
import KSeFIntelligence

@Suite struct ModelManifestTests {
    @Test func everyBundledModelHasHashLicenseAndEvaluationMetadata() throws {
        let manifest = try ModelManifest.loadBundled()
        #expect(manifest.sha256.count == 64)
        #expect(!manifest.licenseSPDX.isEmpty)
        #expect(manifest.evaluationDatasetVersion != nil)
        #expect(manifest.framework == "CoreML")
        #expect(manifest.releaseStatus == "placeholder")
        #expect(manifest.limitations.contains { $0.localizedCaseInsensitiveContains("not trained") })
    }

    @Test func registryVerifiesBundledFixtureHash() throws {
        let verified = try CoreMLModelRegistry.bundled().loadVerified()
        #expect(verified.manifest.modelID == "ranking-placeholder-v0")
        #expect(verified.data.count == verified.manifest.artifactSizeBytes)
        #expect(verified.manifest.artifactPath.hasSuffix(".mlmodel"))
    }

    @Test func corruptBytesFailClosed() throws {
        let good = try ModelManifest.loadBundled()
        let registry = CoreMLModelRegistry(
            manifest: good,
            artifactData: Data("tampered".utf8)
        )
        #expect(throws: IntelligenceError.self) {
            try registry.loadVerified()
        }
    }

    @Test func missingArtifactFailClosed() throws {
        let good = try ModelManifest.loadBundled()
        let registry = CoreMLModelRegistry(manifest: good, artifactData: nil)
        #expect(throws: IntelligenceError.modelArtifactMissing) {
            try registry.loadVerified()
        }
    }
}

@Suite struct StubEmbeddingTests {
    @Test func identicalInputsAreDeterministic() async throws {
        let embedder = try StubDeterministicEmbedder(
            verified: CoreMLModelRegistry.bundled().loadVerified()
        )
        let a = try await embedder.embed("Acme Sp. z o.o. FV/1")
        let b = try await embedder.embed("Acme Sp. z o.o. FV/1")
        #expect(a.values == b.values)
        #expect(a.values.count == StubDeterministicEmbedder.dimensions)
        #expect(a.provenance.execution == .onDevice)
    }
}

@Suite struct CoreMLRerankTests {
    @Test func bundledRankingModelLoadsAndCompiles() throws {
        #expect(CoreMLAvailability.isRuntimeAvailable())
        let reranker = try CoreMLCandidateReranker.bundledVerified()
        #expect(reranker as CoreMLCandidateReranker? != nil)
    }

    @Test func nonMlmodelArtifactCannotBuildScorer() throws {
        let good = try ModelManifest.loadBundled()
        // Reuse verified bytes but lie about path so scorer rejects before compile.
        let fake = ModelManifestEntry(
            manifestVersion: good.manifestVersion,
            modelID: good.modelID,
            version: good.version,
            framework: good.framework,
            sha256: good.sha256,
            artifactPath: "models/fixtures/not-a-model.bin",
            artifactSizeBytes: good.artifactSizeBytes,
            licenseSPDX: good.licenseSPDX,
            evaluationDatasetVersion: good.evaluationDatasetVersion,
            releaseStatus: good.releaseStatus,
            intendedUse: good.intendedUse,
            limitations: good.limitations
        )
        let verified = try CoreMLModelRegistry(
            manifest: fake,
            artifactData: try CoreMLModelRegistry.bundled().loadVerified().data
        ).loadVerified()
        #expect(throws: IntelligenceError.providerUnavailable) {
            _ = try RankingPlaceholderScorer(verified: verified)
        }
    }

    @Test func placeholderScoreMatchesConfidencePlusSemanticBlend() throws {
        let scorer = try RankingPlaceholderScorer(
            verified: CoreMLModelRegistry.bundled().loadVerified()
        )
        let score = try scorer.score(confidence: 90, semantic: 0.25)
        #expect(abs(score - 90.25) < 0.001)
    }

    @Test func rerankerNeverChangesTheCandidateSetOrAllocationAmounts() async throws {
        let amount = Money(rawAmount: "100.50", currency: .pln)!
        let input = [
            ReviewCandidate(
                id: SuggestionID(rawValue: "s2"),
                invoiceID: InvoiceID(rawValue: "inv-2"),
                bankTransactionID: BankTransactionID(rawValue: "tx-2"),
                confidence: 40,
                proposedAmount: amount,
                counterpartyHint: "Beta"
            ),
            ReviewCandidate(
                id: SuggestionID(rawValue: "s1"),
                invoiceID: InvoiceID(rawValue: "inv-1"),
                bankTransactionID: BankTransactionID(rawValue: "tx-1"),
                confidence: 90,
                proposedAmount: Money(rawAmount: "12.00", currency: .pln),
                counterpartyHint: "Acme"
            ),
        ]
        let reranker = try CoreMLCandidateReranker.bundledVerified()
        let output = try await reranker.rank(
            input,
            context: RankingContext(queryText: "Acme")
        )
        try RankingIntegrity.validate(input: input, output: output)
        #expect(Set(output.map(\.id)) == Set(input.map(\.id)))
        #expect(output.allSatisfy { ranked in
            ranked.candidate.proposedAmount == input.first { $0.id == ranked.id }?.proposedAmount
        })
        #expect(output.first?.provenance.modelID == "ranking-placeholder-v0")
    }

    @Test func coordinatorFallsBackToDeterministicWhenCoreMLUnavailable() async throws {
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
            coreMLReranker: nil,
            coreMLAvailable: { false }
        )
        let ranked = try await coordinator.rankCandidates(
            candidates,
            context: RankingContext(),
            orgPolicy: .onDeviceOnly,
            userSettings: .default
        )
        #expect(ranked.map(\.id.rawValue) == ["b", "a"])
        #expect(
            ranked.allSatisfy {
                $0.provenance.providerID == DeterministicCandidateReranker.providerID
            }
        )
    }
}
