import Foundation
import Testing
import KSeFDomain

@Suite struct InvoiceFilterMatchingTests {
    let today = "2026-07-21"

    @Test func linkedDocumentRelationFilterUsesLocalIDSet() {
        let linked = fixture(id: "1")
        let other = fixture(id: "2")
        let filter = InvoiceFilter(involvedInDocumentRelations: true)
        let related: Set<InvoiceID> = [InvoiceID(rawValue: "1")]
        #expect(filter.matches(linked, today: today, relatedInvoiceIDs: related))
        #expect(!filter.matches(other, today: today, relatedInvoiceIDs: related))
        #expect(filter.chips.contains { $0.field == .involvedInDocumentRelations })
    }

    @Test func exactKSeFAndNIPMatch() {
        let hit = fixture(
            id: "1",
            nip: "5260250274",
            ksef: "5260250274-20260615-0123456789AB-CD"
        )
        let miss = fixture(id: "2", nip: "5252344022", ksef: nil)

        var filter = InvoiceFilter(ksefNumber: "5260250274-20260615-0123456789AB-CD")
        #expect(filter.matches(hit, today: today))
        #expect(!filter.matches(miss, today: today))

        filter = InvoiceFilter(counterpartyNIP: "5260250274")
        #expect(filter.matches(hit, today: today))
        #expect(!filter.matches(miss, today: today))
    }

    @Test func amountAndOverdueFilter() {
        let overdueBig = fixture(
            id: "1",
            gross: "15000.00",
            dueDate: "2026-07-01",
            state: .unpaid
        )
        let paidSmall = fixture(
            id: "2",
            gross: "100.00",
            dueDate: "2026-07-01",
            state: .paid
        )
        let future = fixture(
            id: "3",
            gross: "20000.00",
            dueDate: "2026-08-01",
            state: .unpaid
        )

        let filter = InvoiceFilter(
            dueState: .overdue,
            amount: .init(
                comparison: .greaterThan,
                value: Money(rawAmount: "10000", currency: .pln)!
            )
        )
        let matches = filter.applying(to: [overdueBig, paidSmall, future], today: today)
        #expect(matches.map(\.id.rawValue) == ["1"])
    }

    @Test func unsupportedClausesDoNotAffectMatching() {
        let invoice = fixture(id: "1")
        let filter = InvoiceFilter(
            unsupportedClauses: ["IBAN filter: PL61109010140000071219812874"]
        )
        #expect(filter.matches(invoice, today: today))
        #expect(filter.chips.contains { $0.field == .unsupported })
    }

    @Test func clearingChipRemovesClause() {
        var filter = InvoiceFilter(
            direction: .payable,
            dueState: .overdue,
            unsupportedClauses: ["country: DE"]
        )
        let chips = filter.chips
        #expect(chips.count == 3)
        if let due = chips.first(where: { $0.field == .dueState }) {
            filter.clear(due)
        }
        #expect(filter.dueState == nil)
        #expect(filter.direction == .payable)
        if let unsupported = filter.chips.first(where: { $0.field == .unsupported }) {
            filter.clear(unsupported)
        }
        #expect(filter.unsupportedClauses.isEmpty)
    }

    @Test func counterpartyTextAndIssueRange() {
        let acme = fixture(id: "1", counterparty: "Acme Widgets", issueDate: "2026-05-10")
        let other = fixture(id: "2", counterparty: "Other Co", issueDate: "2026-01-01")
        let filter = InvoiceFilter(
            counterpartyText: "acme",
            issuedAfter: "2026-04-01",
            issuedBefore: "2026-06-30"
        )
        #expect(filter.matches(acme, today: today))
        #expect(!filter.matches(other, today: today))
    }

    private func fixture(
        id: String,
        counterparty: String = "Testowa Firma",
        nip: String? = nil,
        ksef: String? = nil,
        gross: String = "1230.00",
        issueDate: String = "2026-06-15",
        dueDate: String? = "2026-07-15",
        state: PaymentState = .unpaid
    ) -> InvoiceSummary {
        InvoiceSummary(
            id: InvoiceID(rawValue: id),
            organizationID: OrganizationID(rawValue: "org-demo"),
            direction: .payable,
            counterpartyName: counterparty,
            counterpartyNIP: nip,
            invoiceNumber: "FV/\(id)",
            ksefNumber: ksef,
            issueDate: issueDate,
            dueDate: dueDate,
            grossAmount: Money(rawAmount: gross, currency: .pln)!,
            openAmount: Money(rawAmount: gross, currency: .pln)!,
            paymentState: state,
            resourceVersion: "v1"
        )
    }
}
