import Foundation
import KSeFDomain

/// Stable confidence-desc ranking with no model. Preserves amounts and set.
public struct DeterministicCandidateReranker: CandidateReranking, Sendable {
    public static let providerID = "deterministic-rerank-v1"

    public init() {}

    public func rank(
        _ candidates: [ReviewCandidate],
        context: RankingContext
    ) async throws -> [RankedCandidate] {
        _ = context
        let provenance = IntelligenceProvenance(
            providerID: Self.providerID,
            execution: .deterministic,
            generatedAt: Date()
        )
        return candidates
            .sorted { lhs, rhs in
                if lhs.confidence != rhs.confidence {
                    return lhs.confidence > rhs.confidence
                }
                return lhs.id.rawValue < rhs.id.rawValue
            }
            .map { candidate in
                RankedCandidate(
                    candidate: candidate,
                    score: Float(candidate.confidence),
                    provenance: provenance
                )
            }
    }
}

/// Asserts rerank output is a permutation with identical proposed amounts.
public enum RankingIntegrity {
    public static func validate(
        input: [ReviewCandidate],
        output: [RankedCandidate]
    ) throws {
        let inputIDs = Set(input.map(\.id))
        let outputIDs = Set(output.map(\.id))
        guard inputIDs == outputIDs, input.count == output.count else {
            throw IntelligenceError.invalidModelOutput(
                reason: "reranker changed the candidate set"
            )
        }
        let amounts = Dictionary(
            uniqueKeysWithValues: input.map { ($0.id, $0.proposedAmount) }
        )
        for ranked in output {
            guard amounts[ranked.id] == ranked.candidate.proposedAmount else {
                throw IntelligenceError.invalidModelOutput(
                    reason: "reranker mutated proposedAmount"
                )
            }
        }
    }
}
