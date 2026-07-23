import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Runtime + compile-time availability for Apple Foundation Models.
/// ponytail: Xcode 26 APIs may drift — keep checks behind `#available` / `canImport`.
public enum FoundationModelsAvailability: Sendable {
    public static var isCompileTimeAvailable: Bool {
        #if canImport(FoundationModels)
        true
        #else
        false
        #endif
    }

    /// True when the on-device system language model can serve requests.
    /// Never consults Private Cloud Compute (network off by default).
    public static func isRuntimeAvailable() -> Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return true
            case .unavailable:
                return false
            @unknown default:
                return false
            }
        }
        return false
        #else
        return false
        #endif
    }
}
