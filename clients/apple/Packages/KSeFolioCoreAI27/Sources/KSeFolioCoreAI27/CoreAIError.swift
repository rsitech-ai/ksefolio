import Foundation

/// Errors for the isolated Core AI adapter.
/// Real asset/runtime cases land with Plan 06 Task 3; stubs stay fail-closed.
public enum CoreAIError: Error, Equatable, Sendable {
    /// Core AI framework is not present in the current SDK toolchain.
    case frameworkUnavailable
    /// Production enablement is blocked pending final Xcode 27 and release gates.
    case productionGateBlocked
    case assetHashMismatch
    case invalidOutput
}
