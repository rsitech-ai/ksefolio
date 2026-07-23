import Foundation

#if canImport(CoreAI)
import CoreAI
#endif

/// Compile-time / runtime availability for Apple Core AI (OS 27+).
///
/// Stubbed until final Xcode 27 ships. Stable apps must not link this package.
/// ponytail: canImport keeps SwiftPM green on Xcode 26; real providers land
/// only after check_final_sdk.sh and parity gates (Plan 06 Tasks 3–8).
public enum CoreAIAvailability: Sendable {
    public static var isCompileTimeAvailable: Bool {
        #if canImport(CoreAI)
        true
        #else
        false
        #endif
    }

    /// Always false until final OS 27 + Core AI and release decision enable it.
    public static var isProductionEnabled: Bool { false }

    public static func isRuntimeAvailable() -> Bool {
        #if canImport(CoreAI)
        if #available(iOS 27.0, macOS 27.0, *) {
            // Final-SDK gate records the real probe (AIModel / device matrix).
            return false
        }
        return false
        #else
        return false
        #endif
    }
}
