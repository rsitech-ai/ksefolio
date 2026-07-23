import Foundation
import Testing
import KSeFAppSupport
import KSeFDomain

@Suite struct DeepLinkRouterTests {
    @Test func parsesOverview() {
        let url = URL(string: "ksef://organization/org-1/overview")!
        #expect(DeepLinkRouter.command(from: url) == .openOverview)
        #expect(DeepLinkRouter.organizationID(from: url) == OrganizationID(rawValue: "org-1"))
    }

    @Test func parsesInvoice() {
        let url = URL(string: "ksef://organization/org-1/invoice/inv-9")!
        #expect(DeepLinkRouter.command(from: url) == .openInvoice(InvoiceID(rawValue: "inv-9")))
        #expect(DeepLinkRouter.organizationID(from: url) == OrganizationID(rawValue: "org-1"))
    }

    @Test func parsesReconciliation() {
        let url = URL(string: "ksef://organization/org-1/reconciliation")!
        #expect(DeepLinkRouter.command(from: url) == .openReconciliationInbox)
        let withSuggestion = URL(string: "ksef://organization/org-1/reconciliation/sug-1")!
        #expect(
            DeepLinkRouter.command(from: withSuggestion)
                == .openReconciliationSuggestion(SuggestionID(rawValue: "sug-1"))
        )
    }

    @Test func parsesBankingTransaction() {
        let url = URL(string: "ksef://organization/org-1/banking/btx-42")!
        #expect(
            DeepLinkRouter.command(from: url)
                == .openBankTransaction(BankTransactionID(rawValue: "btx-42"))
        )
        #expect(DeepLinkRouter.organizationID(from: url) == OrganizationID(rawValue: "org-1"))
    }

    @Test func parsesSync() {
        let url = URL(string: "ksef://organization/org-1/operations/sync")!
        #expect(DeepLinkRouter.command(from: url) == .openSyncHealth)
    }

    @Test func parsesOpaqueNotification() {
        let url = URL(string: "ksef://organization/org-1/notification/evt-opaque-9")!
        #expect(DeepLinkRouter.command(from: url) == .openNotification(eventID: "evt-opaque-9"))
        #expect(DeepLinkRouter.organizationID(from: url) == OrganizationID(rawValue: "org-1"))
    }

    @Test func extractsOrganizationIDWithoutTrustingAuth() {
        // Org id is a navigation hint only — membership check lives in AppEnvironment.
        let url = URL(string: "ksef://organization/not-a-member/overview")!
        #expect(DeepLinkRouter.organizationID(from: url) == OrganizationID(rawValue: "not-a-member"))
        #expect(DeepLinkRouter.command(from: url) == .openOverview)
    }

    @Test func membershipGateFailsClosedForForeignOrg() {
        let member = OrganizationID(rawValue: "org-1")
        let foreign = OrganizationID(rawValue: "not-a-member")
        let memberships = ["org-1", "org-2"]
        #expect(DeepLinkRouter.isMember(member, of: memberships))
        #expect(!DeepLinkRouter.isMember(foreign, of: memberships))
        #expect(!DeepLinkRouter.isMember(member, of: []))
    }

    @Test func rejectsUnknownSchemeAndPath() {
        #expect(DeepLinkRouter.command(from: URL(string: "https://example.com/overview")!) == nil)
        #expect(DeepLinkRouter.organizationID(from: URL(string: "https://example.com/overview")!) == nil)
        #expect(DeepLinkRouter.command(from: URL(string: "ksef://organization/org-1/unknown")!) == nil)
        #expect(DeepLinkRouter.command(from: URL(string: "ksef://organization/org-1/operations/other")!) == nil)
        #expect(DeepLinkRouter.command(from: URL(string: "ksef://organization/org-1/banking")!) == nil)
        #expect(DeepLinkRouter.command(from: URL(string: "ksef://organization/org-1/invoice/")!) == nil)
        #expect(DeepLinkRouter.organizationID(from: URL(string: "ksef://invoice/inv-1")!) == nil)
    }
}

@Suite struct NotificationRouterTests {
    @Test func acceptsOpaqueEventIDOnly() {
        let command = NotificationRouter.command(fromUserInfo: [
            "eventID": "opaque-1",
            "category": "reconciliation",
            "routeToken": "suggestion:x",
        ])
        #expect(command == .openNotification(eventID: "opaque-1"))
    }

    @Test func rejectsFinancialPayloadFields() {
        #expect(
            NotificationRouter.command(fromUserInfo: [
                "eventID": "opaque-1",
                "invoiceNumber": "FV/1",
            ]) == nil
        )
        #expect(
            NotificationRouter.command(fromUserInfo: [
                "eventID": "opaque-1",
                "amount": "12.00",
            ]) == nil
        )
    }

    @Test func rejectsMissingEventID() {
        #expect(NotificationRouter.command(fromUserInfo: ["category": "sync"]) == nil)
    }
}
