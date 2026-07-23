import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct AuditResourceTypeLabelTests {
    @Test func knownResourceTypesLocalizeInEnglish() {
        #expect(AuditResourceTypeLabel.display("invoice") == "Invoice")
        #expect(AuditResourceTypeLabel.display("settlement") == "Settlement")
        #expect(AuditResourceTypeLabel.display("bankTransaction") == "Bank transaction")
        #expect(AuditResourceTypeLabel.display("bankImport") == "Bank import")
        #expect(AuditResourceTypeLabel.display("suggestion") == "Suggestion")
        #expect(AuditResourceTypeLabel.display("job") == "Job")
        #expect(AuditResourceTypeLabel.display("clientPolicy") == "Client policy")
        #expect(AuditResourceTypeLabel.display("organization_member") == "Organization member")
        #expect(AuditResourceTypeLabel.display("ksef_credential") == "KSeF credential")
        #expect(AuditResourceTypeLabel.display("dataExport") == "Data export")
        #expect(AuditResourceTypeLabel.display("deletionRequest") == "Deletion request")
        #expect(AuditResourceTypeLabel.display("syncRun") == "Sync run")
        #expect(AuditResourceTypeLabel.display("deviceSession") == "Device session")
    }

    @Test func unknownResourceTypesPassthrough() {
        #expect(AuditResourceTypeLabel.display("future.extension") == "future.extension")
        #expect(AuditResourceTypeLabel.display("") == "")
    }
}
