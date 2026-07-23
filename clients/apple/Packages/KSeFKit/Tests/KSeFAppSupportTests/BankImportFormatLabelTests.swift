import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct BankImportFormatLabelTests {
    @Test func knownFormatsLocalizeInEnglish() {
        #expect(BankImportFormatLabel.display("camt.053") == "CAMT.053")
        #expect(BankImportFormatLabel.display("mt940") == "MT940")
        #expect(BankImportFormatLabel.display("csv") == "CSV")
    }

    @Test func unknownFormatsPassthrough() {
        #expect(BankImportFormatLabel.display("future.extension") == "future.extension")
        #expect(BankImportFormatLabel.display("") == "")
    }
}
