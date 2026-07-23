import Foundation

/// Fail-closed registry stub. Real specialization/cache lives behind final Xcode 27.
public actor CoreAIModelRegistry {
    public init() {}

    public func function(modelID: String, named functionName: String) async throws {
        _ = modelID
        _ = functionName
        if CoreAIAvailability.isCompileTimeAvailable {
            throw CoreAIError.productionGateBlocked
        }
        throw CoreAIError.frameworkUnavailable
    }
}
