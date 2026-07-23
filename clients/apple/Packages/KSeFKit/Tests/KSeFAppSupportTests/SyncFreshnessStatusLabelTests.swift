import Foundation
import KSeFAPI
import Testing
@testable import KSeFAppSupport

@Suite struct SyncFreshnessStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(SyncFreshnessStatusLabel.display("known") == "Known")
        #expect(SyncFreshnessStatusLabel.display("unknown") == "Unknown")
    }

    @Test func extensionStatusesFailSafeAndUseABoundedLabel() {
        let future = SyncFreshnessDTO(
            status: "degraded",
            lastSuccessAt: "2026-07-23T10:00:00Z"
        )

        #expect(!future.isKnown)
        #expect(future.isUnknown)
        #expect(SyncFreshnessStatusLabel.display(future.status) == "Unknown")
        #expect(SyncFreshnessStatusLabel.display("") == "Unknown")
    }
}
