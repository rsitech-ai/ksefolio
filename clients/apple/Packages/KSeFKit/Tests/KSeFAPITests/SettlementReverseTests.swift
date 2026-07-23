import Foundation
import Testing
import KSeFAPI
import KSeFDomain

@Suite struct SettlementReverseTests {
    @Test func decodesSettlementReverseResult() throws {
        let data = Data(
            """
            {
              "settlementEventID": "22222222-2222-2222-2222-222222222222",
              "reversesEventID": "11111111-1111-1111-1111-111111111111",
              "invoiceID": "inv-1",
              "amount": {"amount": "40.00", "currency": "PLN"},
              "paymentState": "unpaid",
              "openAmount": {"amount": "100.00", "currency": "PLN"},
              "resourceVersion": "4"
            }
            """.utf8
        )
        let dto = try JSONDecoder().decode(SettlementReverseResultDTO.self, from: data)
        #expect(dto.reversesEventID == "11111111-1111-1111-1111-111111111111")
        #expect(dto.paymentState == .unpaid)
    }

    @Test func settlementEventReversibleUntilReversed() throws {
        let amount = try #require(Money(rawAmount: "40.00", currency: .pln))
        let manual = SettlementEventDTO(
            id: "evt-1", kind: "manual", amount: amount, occurredAt: "2026-07-21T00:00:00Z"
        )
        let reversal = SettlementEventDTO(
            id: "evt-2",
            kind: "reversal",
            amount: amount,
            occurredAt: "2026-07-21T01:00:00Z",
            reversesEventID: "evt-1"
        )
        #expect(manual.isReversible(among: [manual]))
        #expect(!manual.isReversible(among: [manual, reversal]))
    }
}
