import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct ConnectionStatusLabelTests {
    @Test func knownStatusesLocalizeInEnglish() {
        #expect(ConnectionStatusLabel.display("active") == "Active")
        #expect(ConnectionStatusLabel.display("rotated") == "Rotated")
        #expect(ConnectionStatusLabel.display("revoked") == "Revoked")
    }

    @Test func unknownStatusesPassthrough() {
        #expect(ConnectionStatusLabel.display("future.extension") == "future.extension")
        #expect(ConnectionStatusLabel.display("") == "")
    }
}
