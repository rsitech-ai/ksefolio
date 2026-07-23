import Foundation
import KSeFDomain

/// Rule-based advisory anomaly scores from local features only.
///
/// ponytail: ceiling = simple heuristics (median outlier, currency, exact/near
/// remittance dup); upgrade = Core ML / trained detector after labeled eval —
/// never claim ML quality from this provider.
public struct DeterministicAnomalyScorer: AnomalyScoring, Sendable {
    public static let providerID = "deterministic-anomaly-v1"

    /// Minimum same-currency history samples before amount-outlier fires.
    public static let minHistoryForOutlier = 3
    /// Amount is unusual when outside `[median/factor, median*factor]`.
    public static let outlierFactor = Decimal(3)
    /// Remittance must be this long (normalized) before duplicate checks.
    public static let minRemittanceLength = 8

    public init() {}

    public func assess(_ subject: AnomalySubject) async throws -> AnomalyAssessment {
        let amountBefore = subject.amount
        var indicators: [AnomalyIndicator] = []

        if let amount = subject.amount,
           amount.currency != subject.organizationCurrency
        {
            indicators.append(
                AnomalyIndicator(
                    kind: .unusualCurrency,
                    severity: 0.7,
                    // Catalog key; resolves EN in package tests, PL in app Bundle.
                    message: String(
                        localized: "Currency \(amount.currency.rawValue) differs from org default \(subject.organizationCurrency.rawValue) — advisory only"
                    )
                )
            )
        }

        if let outlier = amountOutlier(subject) {
            indicators.append(outlier)
        }

        if let duplicate = duplicateRemittance(subject) {
            indicators.append(duplicate)
        }

        // Integrity: scoring must never mutate the subject's amount.
        assert(subject.amount == amountBefore)

        return AnomalyAssessment(
            suggestionID: subject.suggestionID,
            indicators: indicators.sorted { $0.kind.rawValue < $1.kind.rawValue },
            provenance: IntelligenceProvenance(
                providerID: Self.providerID,
                execution: .deterministic,
                generatedAt: Date()
            )
        )
    }

    private func amountOutlier(_ subject: AnomalySubject) -> AnomalyIndicator? {
        guard let amount = subject.amount else { return nil }
        let history = subject.recentAmounts.filter { $0.currency == amount.currency }
        guard history.count >= Self.minHistoryForOutlier else { return nil }

        let sorted = history.map(\.decimalValue).sorted()
        let median = Self.median(sorted)
        guard median > 0 else { return nil }

        let low = median / Self.outlierFactor
        let high = median * Self.outlierFactor
        let value = amount.decimalValue
        guard value < low || value > high else { return nil }

        return AnomalyIndicator(
            kind: .amountOutlier,
            severity: 0.6,
            message: String(
                localized: "Amount looks unusual vs recent same-currency history for this counterparty — advisory only, not fraud"
            )
        )
    }

    private func duplicateRemittance(_ subject: AnomalySubject) -> AnomalyIndicator? {
        guard let remittance = subject.remittance else { return nil }
        let normalized = Self.normalizeRemittance(remittance)
        guard normalized.count >= Self.minRemittanceLength else { return nil }

        let peers = subject.peerRemittances.map(Self.normalizeRemittance)
        let exact = peers.contains(normalized)
        let near = peers.contains { Self.nearDuplicate(normalized, $0) }
        guard exact || near else { return nil }

        return AnomalyIndicator(
            kind: .duplicateRemittance,
            severity: exact ? 0.8 : 0.55,
            message: String(
                localized: "Transfer title looks similar to another local remittance — possible duplicate, advisory only"
            )
        )
    }

    static func normalizeRemittance(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Near-dup when strings match after stripping digits/punctuation, length ≥ min.
    static func nearDuplicate(_ a: String, _ b: String) -> Bool {
        let sa = a.filter { $0.isLetter || $0.isWhitespace }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let sb = b.filter { $0.isLetter || $0.isWhitespace }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard sa.count >= minRemittanceLength, sb.count >= minRemittanceLength else {
            return false
        }
        return sa == sb && a != b
    }

    static func median(_ sorted: [Decimal]) -> Decimal {
        precondition(!sorted.isEmpty)
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}
