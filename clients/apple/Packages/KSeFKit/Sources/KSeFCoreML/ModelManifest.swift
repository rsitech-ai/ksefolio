import CryptoKit
import Foundation
import KSeFIntelligence

/// SPDX / governance fields for a Core ML (or fixture) artifact.
public struct ModelManifestEntry: Sendable, Equatable, Codable {
    public let manifestVersion: Int
    public let modelID: String
    public let version: String
    public let framework: String
    public let sha256: String
    public let artifactPath: String
    public let artifactSizeBytes: Int
    public let licenseSPDX: String
    public let evaluationDatasetVersion: String?
    public let releaseStatus: String
    public let intendedUse: String?
    public let limitations: [String]

    enum CodingKeys: String, CodingKey {
        case manifestVersion
        case modelID = "model_id"
        case version
        case framework
        case sha256
        case artifactPath
        case artifactSizeBytes
        case licenseSPDX
        case evaluationDatasetVersion
        case releaseStatus
        case intendedUse
        case limitations
    }

    public init(
        manifestVersion: Int,
        modelID: String,
        version: String,
        framework: String,
        sha256: String,
        artifactPath: String,
        artifactSizeBytes: Int,
        licenseSPDX: String,
        evaluationDatasetVersion: String?,
        releaseStatus: String,
        intendedUse: String?,
        limitations: [String]
    ) {
        self.manifestVersion = manifestVersion
        self.modelID = modelID
        self.version = version
        self.framework = framework
        self.sha256 = sha256
        self.artifactPath = artifactPath
        self.artifactSizeBytes = artifactSizeBytes
        self.licenseSPDX = licenseSPDX
        self.evaluationDatasetVersion = evaluationDatasetVersion
        self.releaseStatus = releaseStatus
        self.intendedUse = intendedUse
        self.limitations = limitations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manifestVersion = try c.decode(Int.self, forKey: .manifestVersion)
        modelID = try c.decode(String.self, forKey: .modelID)
        version = try c.decode(String.self, forKey: .version)
        framework = try c.decode(String.self, forKey: .framework)
        sha256 = try c.decode(String.self, forKey: .sha256)
        artifactPath = try c.decode(String.self, forKey: .artifactPath)
        artifactSizeBytes = try c.decode(Int.self, forKey: .artifactSizeBytes)
        licenseSPDX = try c.decode(String.self, forKey: .licenseSPDX)
        evaluationDatasetVersion = try c.decodeIfPresent(String.self, forKey: .evaluationDatasetVersion)
        releaseStatus = try c.decode(String.self, forKey: .releaseStatus)
        intendedUse = try c.decodeIfPresent(String.self, forKey: .intendedUse)
        limitations = try c.decodeIfPresent([String].self, forKey: .limitations) ?? []
    }
}

public enum ModelManifest {
    /// Load the bundled phase-0 stub manifest from package resources.
    public static func loadBundled(bundle: Bundle? = nil) throws -> ModelManifestEntry {
        let bundle = bundle ?? .module
        guard let url = bundle.url(forResource: "model-manifest", withExtension: "json")
        else {
            throw IntelligenceError.modelArtifactMissing
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ModelManifestEntry.self, from: data)
    }
}

/// Verifies artifact SHA-256 before any inference. Fail-closed on mismatch/missing.
public struct CoreMLModelRegistry: Sendable {
    public struct VerifiedArtifact: Sendable {
        public let manifest: ModelManifestEntry
        public let data: Data
    }

    private let manifest: ModelManifestEntry
    private let artifactData: Data?

    public init(manifest: ModelManifestEntry, artifactData: Data?) {
        self.manifest = manifest
        self.artifactData = artifactData
    }

    /// Locate fixture bytes next to the bundled manifest.
    public static func bundled(bundle: Bundle? = nil) throws -> CoreMLModelRegistry {
        let bundle = bundle ?? .module
        let doc = try ModelManifest.loadBundled(bundle: bundle)
        let name = (doc.artifactPath as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        let data = bundle.url(forResource: base, withExtension: ext)
            .flatMap { try? Data(contentsOf: $0) }
        return CoreMLModelRegistry(manifest: doc, artifactData: data)
    }

    /// Hash-verify and return bytes. Throws if missing or SHA-256 mismatch.
    public func loadVerified() throws -> VerifiedArtifact {
        guard let artifactData else {
            throw IntelligenceError.modelArtifactMissing
        }
        let expected = manifest.sha256.lowercased()
        guard expected.count == 64,
              expected.allSatisfy(\.isHexDigit)
        else {
            throw IntelligenceError.modelManifestInvalid(reason: "sha256 must be 64 hex chars")
        }
        guard !manifest.licenseSPDX.isEmpty else {
            throw IntelligenceError.modelManifestInvalid(reason: "licenseSPDX required")
        }
        if artifactData.count != manifest.artifactSizeBytes {
            throw IntelligenceError.modelManifestInvalid(
                reason: "artifact size mismatch"
            )
        }
        let digest = SHA256.hash(data: artifactData)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == expected else {
            throw IntelligenceError.modelHashMismatch
        }
        return VerifiedArtifact(manifest: manifest, data: artifactData)
    }
}
