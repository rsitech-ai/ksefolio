import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct SyncRunStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(SyncRunStatusLabel.display("queued") == "Queued")
        #expect(SyncRunStatusLabel.display("running") == "Running")
        #expect(SyncRunStatusLabel.display("completed") == "Completed")
        #expect(SyncRunStatusLabel.display("failed") == "Failed")
        #expect(SyncRunStatusLabel.display("skipped") == "Skipped")
    }

    @Test func unknownStatusesPassthrough() {
        #expect(SyncRunStatusLabel.display("future.extension") == "future.extension")
        #expect(SyncRunStatusLabel.display("") == "")
    }

    @Test func knownSkipReasonsLocalizeInEnglish() {
        #expect(SyncRunStatusLabel.skipReason("no_credentials") == "No KSeF credentials (dry-run)")
    }

    @Test func unknownSkipReasonsPassthrough() {
        #expect(SyncRunStatusLabel.skipReason("future.extension") == "future.extension")
        #expect(SyncRunStatusLabel.skipReason("") == "")
    }
}
