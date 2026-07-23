import Testing
@testable import KSeFolioCoreAI27

@Suite struct CoreAIAvailabilityTests {
    @Test func productionEnablementIsOff() {
        #expect(CoreAIAvailability.isProductionEnabled == false)
    }

    @Test func registryIsFailClosedWithoutFinalGate() async {
        let registry = CoreAIModelRegistry()
        await #expect(throws: CoreAIError.self) {
            try await registry.function(modelID: "embedding-v1", named: "main")
        }
    }

    @Test func compileTimeAvailabilityMatchesCanImport() {
        #if canImport(CoreAI)
        #expect(CoreAIAvailability.isCompileTimeAvailable)
        #else
        #expect(!CoreAIAvailability.isCompileTimeAvailable)
        #endif
    }
}
