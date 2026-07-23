import Foundation
import Testing
import KSeFAppSupport

@Suite struct A11yIDTests {
    @Test func criticalIDsAreNonEmptyAndUnique() {
        #expect(!A11yID.criticalIDs.isEmpty)
        for id in A11yID.criticalIDs {
            #expect(!id.isEmpty)
            #expect(!id.contains(" "))
        }
        #expect(Set(A11yID.criticalIDs).count == A11yID.criticalIDs.count)
    }

    @Test func criticalFlowIDsMatchStableContract() {
        #expect(A11yID.overviewRefresh == "overview.refresh")
        #expect(A11yID.overviewSwitchOrganization == "overview.switchOrganization")
        #expect(A11yID.invoicesSynchronize == "invoices.synchronize")
        #expect(A11yID.invoiceDetailDownloadSource == "invoiceDetail.downloadSource")
        #expect(A11yID.invoiceDetailReverseSettlement == "invoiceDetail.reverseSettlement")
        #expect(A11yID.invoiceDetailGenerateSummary == "invoiceDetail.generateSummary")
        #expect(A11yID.invoiceDetailSaveLocalNote == "invoiceDetail.saveLocalNote")
        #expect(A11yID.invoiceDetailRecordManualSettlement == "invoiceDetail.recordManualSettlement")
        #expect(A11yID.reviewRefresh == "review.refresh")
        #expect(A11yID.reviewConfirm == "review.confirm")
        #expect(A11yID.reviewReject == "review.reject")
        #expect(A11yID.reviewFxMismatch == "review.fxMismatch")
        #expect(A11yID.reviewAnomalyBadge == "review.anomalyBadge")
        #expect(A11yID.bankClassify == "bank.classify")
        #expect(A11yID.bankClassifySubmit == "bank.classify.submit")
        #expect(A11yID.bankImportChooseFile == "bank.import.chooseFile")
        #expect(A11yID.bankImportReverse == "bank.import.reverse")
        #expect(A11yID.operationsRefresh == "operations.refresh")
        #expect(A11yID.operationsTriggerSync == "operations.triggerSync")
        #expect(A11yID.operationsDegradedSync == "operations.degradedSync")
        #expect(A11yID.operationsRequeue == "operations.requeue")
        #expect(A11yID.reportsRefresh == "reports.refresh")
        #expect(A11yID.reportsSummary == "reports.summary")
        #expect(A11yID.reportsCashFlowSummary == "reports.cashFlowSummary")
        #expect(A11yID.settingsPrivacyMode == "settings.privacyMode")
        #expect(A11yID.settingsRequireLocalAuth == "settings.requireLocalAuth")
        #expect(A11yID.settingsAnomalyIndicators == "settings.anomalyIndicators")
        #expect(A11yID.settingsExport == "settings.export")
        #expect(A11yID.settingsDeletion == "settings.deletion")
        #expect(A11yID.membersRefresh == "members.refresh")
        #expect(A11yID.membersRow == "members.row")
        #expect(A11yID.membersRolePicker == "members.rolePicker")
        #expect(A11yID.tabOverview == "tab.overview")
    }
}
