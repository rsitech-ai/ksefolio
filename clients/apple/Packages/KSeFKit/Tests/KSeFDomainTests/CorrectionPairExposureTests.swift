import Foundation
import Testing

@testable import KSeFDomain

@Suite struct CorrectionPairExposureTests {
    @Test func sumsSameCurrencyOpensForSelfAndCorrectionPeers() throws {
        let selfID = InvoiceID(rawValue: "inv-orig")
        let peerID = InvoiceID(rawValue: "inv-corr")
        let selfOpen = try #require(Money(rawAmount: "1000.00", currency: .pln))
        let peerOpen = try #require(Money(rawAmount: "-200.00", currency: .pln))

        let exposure = try #require(
            CorrectionPairExposure.make(
                selfID: selfID,
                selfOpen: selfOpen,
                correctionPeers: [(peerID, peerOpen)]
            )
        )

        #expect(exposure.lines.count == 2)
        guard case .sum(let total) = exposure.aggregate else {
            Issue.record("expected same-currency sum"); return
        }
        #expect(total.currency == .pln)
        #expect(total.decimalValue == Decimal(string: "800"))
    }

    @Test func mixedCurrenciesShowPerDocWithoutSumming() throws {
        let selfID = InvoiceID(rawValue: "inv-orig")
        let peerID = InvoiceID(rawValue: "inv-corr")
        let selfOpen = try #require(Money(rawAmount: "100.00", currency: .pln))
        let peerOpen = try #require(Money(rawAmount: "20.00", currency: .eur))

        let exposure = try #require(
            CorrectionPairExposure.make(
                selfID: selfID,
                selfOpen: selfOpen,
                correctionPeers: [(peerID, peerOpen)]
            )
        )

        #expect(exposure.aggregate == .mixedCurrency)
        #expect(exposure.lines.map(\.openAmount.currency) == [.pln, .eur])
    }

    @Test func nilWhenNoCorrectionPeers() throws {
        let open = try #require(Money(rawAmount: "10.00", currency: .pln))
        #expect(
            CorrectionPairExposure.make(
                selfID: InvoiceID(rawValue: "inv-1"),
                selfOpen: open,
                correctionPeers: []
            ) == nil
        )
    }

    @Test func extractsOnlyCorrectionRoles() {
        let peers = CorrectionPairExposure.correctionPeerIDs(from: [
            InvoiceDocumentRelation(
                invoiceID: InvoiceID(rawValue: "a"),
                kind: "corrects",
                role: .correctionOf
            ),
            InvoiceDocumentRelation(
                invoiceID: InvoiceID(rawValue: "b"),
                kind: "advances",
                role: .advances
            ),
            InvoiceDocumentRelation(
                invoiceID: InvoiceID(rawValue: "c"),
                kind: "corrects",
                role: .correctedBy
            ),
        ])
        #expect(peers.map(\.rawValue) == ["a", "c"])
    }
}
