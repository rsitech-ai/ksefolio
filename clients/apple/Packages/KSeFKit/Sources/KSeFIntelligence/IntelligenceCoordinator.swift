import Foundation

/// Selects search / summary / ranking providers by org `aiPolicy`, user settings,
/// and runtime availability. Never mutates settlements — advisory outputs only.
public struct IntelligenceCoordinator: Sendable {
    private let deterministicSearch: any SearchInterpreting
    private let foundationSearch: (any SearchInterpreting)?
    private let deterministicSummary: any DocumentSummarizing
    private let foundationSummary: (any DocumentSummarizing)?
    private let foundationModelsAvailable: @Sendable () -> Bool
    private let deterministicReranker: any CandidateReranking
    private let coreMLReranker: (any CandidateReranking)?
    private let coreMLAvailable: @Sendable () -> Bool
    private let anomalyScorer: any AnomalyScoring

    public init(
        deterministicSearch: any SearchInterpreting = DeterministicSearchInterpreter(),
        foundationSearch: (any SearchInterpreting)? = nil,
        deterministicSummary: any DocumentSummarizing = DeterministicDocumentSummarizer(),
        foundationSummary: (any DocumentSummarizing)? = nil,
        foundationModelsAvailable: @escaping @Sendable () -> Bool = { false },
        deterministicReranker: any CandidateReranking = DeterministicCandidateReranker(),
        coreMLReranker: (any CandidateReranking)? = nil,
        coreMLAvailable: @escaping @Sendable () -> Bool = { false },
        anomalyScorer: any AnomalyScoring = DeterministicAnomalyScorer()
    ) {
        self.deterministicSearch = deterministicSearch
        self.foundationSearch = foundationSearch
        self.deterministicSummary = deterministicSummary
        self.foundationSummary = foundationSummary
        self.foundationModelsAvailable = foundationModelsAvailable
        self.deterministicReranker = deterministicReranker
        self.coreMLReranker = coreMLReranker
        self.coreMLAvailable = coreMLAvailable
        self.anomalyScorer = anomalyScorer
    }

    public func interpret(
        _ text: String,
        context: SearchContext,
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) async throws -> InterpretedSearch {
        if shouldUseFoundationModels(orgPolicy: orgPolicy, userSettings: userSettings),
           let foundationSearch
        {
            do {
                return try await foundationSearch.interpret(text, context: context)
            } catch {
                // Fall through to deterministic — FM failure must not block search.
            }
        }
        return try await deterministicSearch.interpret(text, context: context)
    }

    public func summarize(
        _ document: InvoiceSummaryInput,
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) async throws -> GeneratedSummary {
        if shouldUseFoundationModels(orgPolicy: orgPolicy, userSettings: userSettings),
           let foundationSummary
        {
            do {
                return try await foundationSummary.summarize(document)
            } catch {
                // Fall through to template summary.
            }
        }
        return try await deterministicSummary.summarize(document)
    }

    /// Ranking for review-queue display only. Order: Core ML → deterministic.
    /// Never used for settlements, confirm, or reject.
    public func rankCandidates(
        _ candidates: [ReviewCandidate],
        context: RankingContext,
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) async throws -> [RankedCandidate] {
        if shouldUseCoreML(orgPolicy: orgPolicy, userSettings: userSettings),
           let coreMLReranker
        {
            do {
                let ranked = try await coreMLReranker.rank(candidates, context: context)
                try RankingIntegrity.validate(input: candidates, output: ranked)
                return ranked
            } catch {
                // Fall through — corrupt/missing model must not block review UI.
            }
        }
        let ranked = try await deterministicReranker.rank(candidates, context: context)
        try RankingIntegrity.validate(input: candidates, output: ranked)
        return ranked
    }

    public func foundationModelsEligible(
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) -> Bool {
        shouldUseFoundationModels(orgPolicy: orgPolicy, userSettings: userSettings)
    }

    public func coreMLEligible(
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) -> Bool {
        shouldUseCoreML(orgPolicy: orgPolicy, userSettings: userSettings)
    }

    /// Advisory anomaly badges for recon UI. Policy deny → empty indicators.
    /// Never creates candidates, changes amounts, or mutates settlements.
    public func assessAnomalies(
        _ subject: AnomalySubject,
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) async throws -> AnomalyAssessment {
        guard userSettings.allowsAnomalyIndicators(orgPolicy: orgPolicy) else {
            return .empty(
                suggestionID: subject.suggestionID,
                providerID: "policy-denied"
            )
        }
        let amountBefore = subject.amount
        let assessment = try await anomalyScorer.assess(subject)
        guard assessment.suggestionID == subject.suggestionID,
              subject.amount == amountBefore
        else {
            throw IntelligenceError.invalidModelOutput(
                reason: "anomaly scorer mutated subject or suggestion id"
            )
        }
        return assessment
    }

    public func anomalyIndicatorsEligible(
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) -> Bool {
        userSettings.allowsAnomalyIndicators(orgPolicy: orgPolicy)
    }

    private func shouldUseFoundationModels(
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) -> Bool {
        // On-device Foundation Models only. Private Cloud Compute is never selected here;
        // network providers require separate explicit wiring when policy allows.
        userSettings.allowsFoundationModels(orgPolicy: orgPolicy)
            && foundationModelsAvailable()
    }

    private func shouldUseCoreML(
        orgPolicy: OrganizationAIPolicy,
        userSettings: IntelligenceUserSettings
    ) -> Bool {
        userSettings.allowsCoreML(orgPolicy: orgPolicy) && coreMLAvailable()
    }
}
