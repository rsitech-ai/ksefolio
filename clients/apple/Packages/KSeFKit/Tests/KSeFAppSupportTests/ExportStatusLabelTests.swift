import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct ExportStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(ExportStatusLabel.display("queued") == "Queued")
        #expect(ExportStatusLabel.display("running") == "Running")
        #expect(ExportStatusLabel.display("completed") == "Completed")
        #expect(ExportStatusLabel.display("failed") == "Failed")
    }

    @Test func unknownStatusesPassthrough() {
        #expect(ExportStatusLabel.display("future.extension") == "future.extension")
        #expect(ExportStatusLabel.display("") == "")
    }
}
