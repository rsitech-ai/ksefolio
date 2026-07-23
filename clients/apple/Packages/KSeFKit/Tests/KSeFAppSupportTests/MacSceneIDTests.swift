import Foundation
import Testing
import KSeFAppSupport
import KSeFDomain

@Suite struct MacSceneIDTests {
    @Test func sceneIDsMatchDesignSection81() {
        #expect(MacSceneID.main.rawValue == "main")
        #expect(MacSceneID.invoiceDetail.rawValue == "invoice-detail")
        #expect(MacSceneID.reconciliationDetail.rawValue == "reconciliation-detail")
    }

    @Test func invoiceIDRoundTripsForWindowRestoration() throws {
        let id = InvoiceID(rawValue: "inv-window-1")
        let data = try JSONEncoder().encode(id)
        let decoded = try JSONDecoder().decode(InvoiceID.self, from: data)
        #expect(decoded == id)
    }

    @Test func suggestionIDRoundTripsForWindowRestoration() throws {
        let id = SuggestionID(rawValue: "sug-window-1")
        let data = try JSONEncoder().encode(id)
        let decoded = try JSONDecoder().decode(SuggestionID.self, from: data)
        #expect(decoded == id)
    }
}
