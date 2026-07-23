import Foundation

/// Display-only open-amount conservation for an invoice and its correction peers.
/// Not a settlement surface — credit notes stay per-document.
public struct CorrectionPairExposure: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable {
        public let invoiceID: InvoiceID
        public let openAmount: Money
        public var id: String { invoiceID.rawValue }

        public init(invoiceID: InvoiceID, openAmount: Money) {
            self.invoiceID = invoiceID
            self.openAmount = openAmount
        }
    }

    /// Same-currency group open sum, or per-doc lines when currencies differ.
    public enum Aggregate: Sendable, Equatable {
        case sum(Money)
        case mixedCurrency
    }

    public let lines: [Line]
    public let aggregate: Aggregate

    public init(lines: [Line], aggregate: Aggregate) {
        self.lines = lines
        self.aggregate = aggregate
    }

    /// Correction peer IDs from typed detail relations (`correctionOf` / `correctedBy` only).
    public static func correctionPeerIDs(
        from relations: [InvoiceDocumentRelation]
    ) -> [InvoiceID] {
        relations.compactMap { relation in
            switch relation.role {
            case .correctionOf, .correctedBy: relation.invoiceID
            default: nil
            }
        }
    }

    /// Builds exposure for self + resolved correction peers.
    /// Returns `nil` when there are no correction peers (nothing to show).
    public static func make(
        selfID: InvoiceID,
        selfOpen: Money,
        correctionPeers: [(id: InvoiceID, open: Money)]
    ) -> CorrectionPairExposure? {
        guard !correctionPeers.isEmpty else { return nil }
        var lines = [Line(invoiceID: selfID, openAmount: selfOpen)]
        lines.append(contentsOf: correctionPeers.map {
            Line(invoiceID: $0.id, openAmount: $0.open)
        })
        let currencies = Set(lines.map(\.openAmount.currency))
        guard currencies.count == 1 else {
            return CorrectionPairExposure(lines: lines, aggregate: .mixedCurrency)
        }
        var total = selfOpen
        for peer in correctionPeers {
            guard let next = total.adding(peer.open) else {
                return CorrectionPairExposure(lines: lines, aggregate: .mixedCurrency)
            }
            total = next
        }
        return CorrectionPairExposure(lines: lines, aggregate: .sum(total))
    }
}
