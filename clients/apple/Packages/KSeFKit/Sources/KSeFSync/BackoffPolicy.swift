import Foundation

/// Bounded exponential backoff for SSE reconnects.
///
/// Delays grow from `initial` by `multiplier` up to `maximum`. Optional jitter
/// is disabled in tests (`jitterFraction = 0`).
public struct BackoffPolicy: Sendable, Equatable {
    public var initial: Duration
    public var maximum: Duration
    public var multiplier: Double
    /// Fraction of delay applied as random spread in `[-f, +f]`. Use `0` in tests.
    public var jitterFraction: Double

    public init(
        initial: Duration = .milliseconds(500),
        maximum: Duration = .seconds(30),
        multiplier: Double = 2,
        jitterFraction: Double = 0.2
    ) {
        self.initial = initial
        self.maximum = maximum
        self.multiplier = multiplier
        self.jitterFraction = jitterFraction
    }

    /// Delay before attempt `attempt` (1-based). Attempt `0` or less yields `initial`.
    public func delay(forAttempt attempt: Int) -> Duration {
        let n = max(attempt, 1)
        var nanos = Double(initial.nanoseconds)
        let maxNanos = Double(maximum.nanoseconds)
        for _ in 1..<n {
            nanos = min(nanos * multiplier, maxNanos)
        }
        if jitterFraction > 0 {
            let spread = nanos * jitterFraction
            nanos += Double.random(in: -spread...spread)
            nanos = max(nanos, 0)
        }
        return .nanoseconds(Int64(min(nanos, maxNanos)))
    }
}

extension Duration {
    /// Whole nanoseconds, saturating at `Int64.max`.
    var nanoseconds: Int64 {
        let secondsPart = components.seconds * 1_000_000_000
        let attoPart = components.attoseconds / 1_000_000_000
        let sum = secondsPart.addingReportingOverflow(attoPart)
        return sum.overflow ? Int64.max : sum.partialValue
    }
}
