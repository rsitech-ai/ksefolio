import Foundation
import Testing

/// Policy tests documenting Core AI isolation for Plan 06 Task 1.
/// Repo-wide `rg` isolation is enforced by Scripts/coreai27/check_isolation.sh
/// (also wired into Scripts/check_stable_imports.sh and Apple CI).
///
/// This file is not part of a SwiftPM target on the stable graph; runnable
/// isolation is the shell gate + KSeFolioCoreAI27 package tests.
@Suite struct CoreAIIsolationTests {
    @Test func packageIsNotProductionEnabled() {
        #expect(CoreAIIsolationPolicy.stableAppsMustNotLinkCoreAI)
        #expect(!CoreAIIsolationPolicy.productionCoreAIEnabled)
    }
}

enum CoreAIIsolationPolicy {
    static let stableAppsMustNotLinkCoreAI = true
    static let productionCoreAIEnabled = false
}
