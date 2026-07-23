import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct DeadLetterJobKindLabelTests {
    @Test func knownKindsLocalizeInEnglish() {
        #expect(DeadLetterJobKindLabel.display("reconcile_org") == "Organization reconcile")
        #expect(DeadLetterJobKindLabel.display("bank_import.parse") == "Bank import parse")
        #expect(DeadLetterJobKindLabel.display("ksef.sync") == "KSeF sync")
        #expect(DeadLetterJobKindLabel.display("org.export") == "Organization export")
    }

    @Test func unknownKindsPassthrough() {
        #expect(DeadLetterJobKindLabel.display("future.extension") == "future.extension")
        #expect(DeadLetterJobKindLabel.display("") == "")
    }
}
