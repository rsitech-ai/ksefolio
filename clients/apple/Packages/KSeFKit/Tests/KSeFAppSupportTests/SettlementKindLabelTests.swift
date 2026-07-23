import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct SettlementKindLabelTests {
    @Test func knownKindsLocalizeInEnglish() {
        #expect(SettlementKindLabel.display("allocation") == "Allocation")
        #expect(SettlementKindLabel.display("manual") == "Manual")
        #expect(SettlementKindLabel.display("reversal") == "Reversal")
    }

    @Test func unknownKindsPassthrough() {
        #expect(SettlementKindLabel.display("future.extension") == "future.extension")
        #expect(SettlementKindLabel.display("") == "")
    }
}
