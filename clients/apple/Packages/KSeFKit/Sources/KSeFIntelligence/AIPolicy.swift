import Foundation

/// Organization AI policy from bootstrap (`ClientPolicyDTO.aiPolicy`).
/// Unknown values fail closed for network intelligence and allow on-device only.
public enum OrganizationAIPolicy: String, Sendable, Equatable, Codable {
    case aiDisabled
    case onDeviceOnly
    case onDeviceWithDownloadableModels
    case managedNetworkProviderAllowed

    /// Maps wire strings; unknown → onDeviceOnly (never silently enable network/PCC).
    public static func fromWire(_ raw: String) -> OrganizationAIPolicy {
        OrganizationAIPolicy(rawValue: raw) ?? .onDeviceOnly
    }

    public var allowsOnDeviceModels: Bool {
        switch self {
        case .aiDisabled: false
        case .onDeviceOnly, .onDeviceWithDownloadableModels, .managedNetworkProviderAllowed:
            true
        }
    }

    /// Private Cloud Compute / managed network providers. Off unless org explicitly allows.
    public var allowsNetworkIntelligence: Bool {
        self == .managedNetworkProviderAllowed
    }
}

/// Per-user intelligence preferences. Never mutate settlements.
public struct IntelligenceUserSettings: Sendable, Equatable, Codable {
    /// Master switch — when false, only deterministic providers run.
    public var intelligenceEnabled: Bool
    /// Force deterministic parsers/templates even when on-device models are available.
    public var preferDeterministicOnly: Bool
    /// Explicit opt-in for network / Private Cloud Compute. Default off.
    public var allowPrivateCloudCompute: Bool
    /// Advisory anomaly badges on recon UI. Deny wins with master / org policy.
    public var anomalyIndicatorsEnabled: Bool

    public static let `default` = IntelligenceUserSettings(
        intelligenceEnabled: true,
        preferDeterministicOnly: false,
        allowPrivateCloudCompute: false,
        anomalyIndicatorsEnabled: true
    )

    public init(
        intelligenceEnabled: Bool = true,
        preferDeterministicOnly: Bool = false,
        allowPrivateCloudCompute: Bool = false,
        anomalyIndicatorsEnabled: Bool = true
    ) {
        self.intelligenceEnabled = intelligenceEnabled
        self.preferDeterministicOnly = preferDeterministicOnly
        self.allowPrivateCloudCompute = allowPrivateCloudCompute
        self.anomalyIndicatorsEnabled = anomalyIndicatorsEnabled
    }

    public func allowsFoundationModels(orgPolicy: OrganizationAIPolicy) -> Bool {
        intelligenceEnabled
            && !preferDeterministicOnly
            && orgPolicy.allowsOnDeviceModels
    }

    /// Core ML custom models (embeddings / reranking). Same on-device gate as FM.
    public func allowsCoreML(orgPolicy: OrganizationAIPolicy) -> Bool {
        allowsFoundationModels(orgPolicy: orgPolicy)
    }

    /// Deterministic advisory anomaly heuristics. Deny wins; still allowed when
    /// `preferDeterministicOnly` because the scorer is not model-backed.
    public func allowsAnomalyIndicators(orgPolicy: OrganizationAIPolicy) -> Bool {
        intelligenceEnabled
            && anomalyIndicatorsEnabled
            && orgPolicy != .aiDisabled
    }

    public func allowsPrivateCloudCompute(orgPolicy: OrganizationAIPolicy) -> Bool {
        allowPrivateCloudCompute && orgPolicy.allowsNetworkIntelligence
    }
}
