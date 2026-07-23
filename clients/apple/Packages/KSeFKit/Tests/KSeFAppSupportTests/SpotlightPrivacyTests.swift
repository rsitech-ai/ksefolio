import Foundation
import Testing
import KSeFAppSupport
import KSeFDomain
import KSeFTestSupport

@Suite struct SpotlightPrivacyTests {
    @Test func spotlightIsEmptyWhenPolicyDisablesIndexing() async {
        let store = RecordingSpotlightStore()
        let indexer = SpotlightIndexer(store: store)
        await indexer.rebuild(
            from: [SyntheticFixtures.invoice(id: "1")],
            policy: .disabled
        )
        let items = await store.indexedItems
        #expect(items.isEmpty)
    }

    @Test func enabledPolicyIndexesMinimalFieldsOnly() async {
        let store = RecordingSpotlightStore()
        let indexer = SpotlightIndexer(store: store)
        let invoice = SyntheticFixtures.invoice(id: "1")
        await indexer.rebuild(from: [invoice], policy: .enabled)
        let items = await store.indexedItems
        #expect(items.count == 1)
        #expect(items[0].invoiceNumber == invoice.invoiceNumber)
        #expect(items[0].counterpartyName == invoice.counterpartyName)
        // Mirror check: Spotlight item type has no amount / IBAN fields.
        let labels = Set(Mirror(reflecting: items[0]).children.compactMap(\.label))
        #expect(labels.isDisjoint(with: ["iban", "rawXML", "bankAccount", "paymentTitle", "grossAmount", "openAmount"]))
    }

    @Test func invoiceEntityExcludesBankAndRawDocumentFields() {
        let entity = InvoiceEntity(SyntheticFixtures.invoice(id: "1"))
        let labels = Set(Mirror(reflecting: entity).children.compactMap(\.label))
        #expect(labels.isDisjoint(with: ["iban", "rawXML", "bankAccount", "paymentTitle"]))
    }
}
