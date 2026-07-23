import Foundation
import Testing
@testable import KSeFAppSupport

@Suite struct AuditActionLabelTests {
    @Test func knownActionsLocalizeInEnglish() {
        #expect(AuditActionLabel.display("settlement.confirm") == "Settlement confirmed")
        #expect(AuditActionLabel.display("reconciliation.confirm") == "Settlement confirmed")
        #expect(AuditActionLabel.display("settlement.reject") == "Settlement rejected")
        #expect(AuditActionLabel.display("settlement.manual") == "Manual settlement recorded")
        #expect(AuditActionLabel.display("settlement.allocate") == "Settlement allocated")
        #expect(AuditActionLabel.display("settlement.reverse") == "Settlement reversed")
        #expect(AuditActionLabel.display("bank_import.create") == "Import created")
        #expect(AuditActionLabel.display("bank_import.reverse") == "Import reversed")
        #expect(AuditActionLabel.display("import.reverse") == "Import reversed")
        #expect(AuditActionLabel.display("bank_transaction.classify") == "Bank transaction classified")
        #expect(AuditActionLabel.display("device.revoke") == "Device revoked")
        #expect(AuditActionLabel.display("policy.update") == "Policy updated")
        #expect(AuditActionLabel.display("job.requeue") == "Job requeued")
        #expect(AuditActionLabel.display("sync.enqueue") == "Sync enqueued")
        #expect(AuditActionLabel.display("invoice.export_raw") == "Raw invoice exported")
        #expect(AuditActionLabel.display("organization.member.role_change") == "Member role changed")
        #expect(AuditActionLabel.display("organization.export.request") == "Organization export requested")
        #expect(AuditActionLabel.display("organization.export.complete") == "Organization export completed")
        #expect(AuditActionLabel.display("user.deletion_request") == "Deletion requested")
    }

    @Test func unknownActionsPassthrough() {
        #expect(AuditActionLabel.display("future.extension") == "future.extension")
        #expect(AuditActionLabel.display("") == "")
    }
}
