import CoreML
import CryptoKit
import Foundation
import KSeFIntelligence

/// Deterministic embedding from verified fixture metadata + text hash.
///
/// ponytail: ceiling = 32-D SHA hash features, not a trained sentence model;
/// upgrade = licensed Core ML multilingual embedder after SPDX + eval gates.
public struct StubDeterministicEmbedder: SemanticEmbedding, Sendable {
    public static let providerID = "coreml-stub-embed-v0"
    public static let dimensions = 32

    private let modelID: String
    private let modelVersion: String

    public init(verified: CoreMLModelRegistry.VerifiedArtifact) {
        self.modelID = verified.manifest.modelID
        self.modelVersion = verified.manifest.version
    }

    public init(modelID: String, modelVersion: String) {
        self.modelID = modelID
        self.modelVersion = modelVersion
    }

    public func embed(_ text: String) async throws -> EmbeddingVector {
        let normalized = Self.normalize(text)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        var values = [Float](repeating: 0, count: Self.dimensions)
        let bytes = Array(digest)
        for i in 0..<Self.dimensions {
            let b = Float(bytes[i % bytes.count])
            values[i] = (b / 255.0) * 2 - 1
        }
        // L2 normalize for cosine-friendly scores.
        let norm = sqrt(values.reduce(Float(0)) { $0 + $1 * $1 })
        if norm > 0 {
            values = values.map { $0 / norm }
        }
        return EmbeddingVector(
            values: values,
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                modelID: modelID,
                modelVersion: modelVersion,
                execution: .onDevice,
                generatedAt: Date()
            )
        )
    }

    static func normalize(_ text: String) -> String {
        String(text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
    }
}

/// Loads the bundled ranking `.mlmodel`, compiles it, and scores feature pairs.
///
/// ponytail: ceiling = placeholder linear graph (confidence + semantic), not
/// trained on customer data; upgrade = replace artifact from
/// `compile_ranking_placeholder_model.py` / Create ML after labeled offline train.
public final class RankingPlaceholderScorer: @unchecked Sendable {
    public static let providerID = "coreml-ranking-placeholder-v0"

    private let model: MLModel
    private let compiledURL: URL
    private let modelID: String
    private let modelVersion: String

    public var provenanceModelID: String { modelID }
    public var provenanceModelVersion: String { modelVersion }

    public init(verified: CoreMLModelRegistry.VerifiedArtifact) throws {
        let path = verified.manifest.artifactPath.lowercased()
        guard path.hasSuffix(".mlmodel") || path.hasSuffix(".mlmodelc") else {
            throw IntelligenceError.providerUnavailable
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "\(verified.manifest.modelID)-\(UUID().uuidString).mlmodel"
            )
        try verified.data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let compiled = try MLModel.compileModel(at: tmp)
        self.model = try MLModel(contentsOf: compiled)
        self.compiledURL = compiled
        self.modelID = verified.manifest.modelID
        self.modelVersion = verified.manifest.version
    }

    deinit {
        try? FileManager.default.removeItem(at: compiledURL)
    }

    /// Features: `[confidence_0_100, semantic_cosine]` → linear placeholder score.
    public func score(confidence: Float, semantic: Float) throws -> Float {
        let arr = try MLMultiArray(shape: [2], dataType: .float32)
        arr[0] = NSNumber(value: confidence)
        arr[1] = NSNumber(value: semantic)
        let input = try MLDictionaryFeatureProvider(dictionary: ["features": arr])
        let out = try model.prediction(from: input)
        guard let multi = out.featureValue(for: "score")?.multiArrayValue else {
            throw IntelligenceError.invalidModelOutput(reason: "missing score")
        }
        return Float(truncating: multi[0])
    }
}

/// Cosine-feature reranker over Core ML placeholder (or throws → coordinator fallback).
/// Preserves candidate set + amounts.
public struct CoreMLCandidateReranker: CandidateReranking, Sendable {
    public static let providerID = "coreml-stub-rerank-v0"

    private let embedder: any SemanticEmbedding
    private let scorer: RankingPlaceholderScorer

    public init(embedder: any SemanticEmbedding, scorer: RankingPlaceholderScorer) {
        self.embedder = embedder
        self.scorer = scorer
    }

    /// Fail-closed factory: hash-verify artifact, compile Core ML graph, else throw.
    public static func bundledVerified() throws -> CoreMLCandidateReranker {
        let registry = try CoreMLModelRegistry.bundled()
        let verified = try registry.loadVerified()
        let scorer = try RankingPlaceholderScorer(verified: verified)
        let embedder = StubDeterministicEmbedder(verified: verified)
        return CoreMLCandidateReranker(embedder: embedder, scorer: scorer)
    }

    public func rank(
        _ candidates: [ReviewCandidate],
        context: RankingContext
    ) async throws -> [RankedCandidate] {
        let query = context.queryText.map(StubDeterministicEmbedder.normalize) ?? ""
        let queryVec: [Float]
        if query.isEmpty {
            queryVec = []
        } else {
            queryVec = try await embedder.embed(query).values
        }

        var ranked: [RankedCandidate] = []
        ranked.reserveCapacity(candidates.count)
        for candidate in candidates {
            let text = [
                candidate.counterpartyHint,
                candidate.remittanceHint,
                candidate.invoiceID.rawValue,
                "\(candidate.confidence)",
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            let vec = try await embedder.embed(text).values
            let semantic: Float
            if queryVec.isEmpty {
                semantic = 0
            } else {
                semantic = Self.cosine(queryVec, vec)
            }
            let score = try scorer.score(
                confidence: Float(candidate.confidence),
                semantic: semantic
            )
            let provenance = IntelligenceProvenance(
                providerID: Self.providerID,
                modelID: scorer.provenanceModelID,
                modelVersion: scorer.provenanceModelVersion,
                execution: .onDevice,
                generatedAt: Date()
            )
            ranked.append(
                RankedCandidate(candidate: candidate, score: score, provenance: provenance)
            )
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.id.rawValue < rhs.id.rawValue
        }
        return ranked
    }

    private static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
        }
        return dot
    }
}

/// True when the bundled ranking `.mlmodel` verifies and compiles.
public enum CoreMLAvailability: Sendable {
    public static func isRuntimeAvailable() -> Bool {
        (try? CoreMLCandidateReranker.bundledVerified()) != nil
    }
}
