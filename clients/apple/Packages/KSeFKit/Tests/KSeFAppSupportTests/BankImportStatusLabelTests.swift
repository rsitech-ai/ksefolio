import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct BankImportStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(BankImportStatusLabel.display("quarantined") == "Quarantined")
        #expect(BankImportStatusLabel.display("parsed") == "Parsed")
        #expect(BankImportStatusLabel.display("committed") == "Committed")
        #expect(BankImportStatusLabel.display("reversed") == "Reversed")
        #expect(BankImportStatusLabel.display("failed") == "Failed")
    }

    @Test func unknownStatusesPassthrough() {
        #expect(BankImportStatusLabel.display("future.extension") == "future.extension")
        #expect(BankImportStatusLabel.display("") == "")
    }
}
