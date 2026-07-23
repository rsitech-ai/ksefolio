import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct DeletionStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(DeletionStatusLabel.display("recorded") == "Recorded")
        #expect(DeletionStatusLabel.display("operator_review") == "Operator review")
        #expect(DeletionStatusLabel.display("completed") == "Completed")
        #expect(DeletionStatusLabel.display("rejected") == "Rejected")
    }

    @Test func unknownStatusesPassthrough() {
        #expect(DeletionStatusLabel.display("future.extension") == "future.extension")
        #expect(DeletionStatusLabel.display("") == "")
    }
}
