import Foundation
import KSeFDomain

/// Template-based renderer: joins the closed evidence set into a readable
/// sentence and, by construction, cannot introduce facts not in the evidence.
public struct DeterministicExplanationRenderer: ExplanationRendering {
    public static let providerID = "deterministic.explanation.v1"

    public init() {}

    public func render(
        _ evidence: DeterministicEvidence
    ) async throws -> GeneratedExplanation {
        guard !evidence.items.isEmpty else {
            throw IntelligenceError.invalidModelOutput(reason: "empty evidence")
        }
        let text: String
        if evidence.items.count == 1 {
            text = "Suggested because: \(evidence.items[0])."
        } else {
            let head = evidence.items.dropLast().joined(separator: "; ")
            text = "Suggested because: \(head); and \(evidence.items.last!)."
        }
        return GeneratedExplanation(
            text: text,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                execution: .deterministic,
                generatedAt: Date()
            )
        )
    }
}
