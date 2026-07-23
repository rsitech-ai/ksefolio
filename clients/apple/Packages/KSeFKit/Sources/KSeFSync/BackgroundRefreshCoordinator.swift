import Foundation

/// Outcome of one opportunistic background refresh pass (design §20).
public enum BackgroundRefreshOutcome: Equatable, Sendable {
    /// Sync work finished without cancellation.
    case completed
    /// Expiration / cancel fired; durable cursors left at last committed page.
    case cancelledOnExpiration
    /// Scheduler unavailable (simulator / unsigned / no entitlement).
    case skippedUnavailable
}

/// Schedules opportunistic app-refresh work. Implementations must not assume
/// precise timing — the OS decides when (or if) a request runs.
public protocol BackgroundRefreshScheduling: Sendable {
    /// False when BG entitlements / registration are unavailable.
    var isAvailable: Bool { get }

    /// Register the launch-time handler. Safe to call once per process.
    func register(identifier: String, handler: @escaping @Sendable () async -> Void)

    /// Ask the OS for an opportunistic refresh. No wall-clock guarantee.
    func schedule(identifier: String)
}

/// Runs one bounded delta-sync + mutation drain under an expiration signal.
///
/// Expiration cancels the in-flight task. `ClientSyncEngine` / `MutationQueue`
/// only advance durable state after a successful commit, so cancellation leaves
/// cursors and pending rows intact (design §20).
public actor BackgroundRefreshCoordinator {
    public typealias SyncWork = @Sendable () async -> Void

    private let work: SyncWork
    private var inFlight: Task<BackgroundRefreshOutcome, Never>?

    public init(work: @escaping SyncWork) {
        self.work = work
    }

    /// Start one refresh. Concurrent callers await the same in-flight pass.
    @discardableResult
    public func perform() async -> BackgroundRefreshOutcome {
        if let inFlight {
            return await inFlight.value
        }
        let task = Task { await self.execute() }
        inFlight = task
        let outcome = await task.value
        inFlight = nil
        return outcome
    }

    /// Expiration handler: cancel child work; do not roll back committed cursors.
    public func expire() {
        inFlight?.cancel()
    }

    private func execute() async -> BackgroundRefreshOutcome {
        let child = Task { await work() }
        await withTaskCancellationHandler {
            await child.value
        } onCancel: {
            child.cancel()
        }
        if Task.isCancelled || child.isCancelled {
            return .cancelledOnExpiration
        }
        return .completed
    }
}

/// Centralized BG task identifiers (also listed in Info.plist).
public enum BackgroundRefreshIdentifier {
    public static let appRefresh = "dev.ksefolio.community.refresh"
}

/// Test double: records register/schedule and invokes the handler on demand.
public final class MockBackgroundRefreshScheduler: BackgroundRefreshScheduling, @unchecked Sendable {
    public private(set) var isAvailable: Bool
    public private(set) var registeredIdentifier: String?
    public private(set) var scheduleCount = 0
    public private(set) var handler: (@Sendable () async -> Void)?

    public init(isAvailable: Bool = true) {
        self.isAvailable = isAvailable
    }

    public func register(identifier: String, handler: @escaping @Sendable () async -> Void) {
        guard isAvailable else { return }
        registeredIdentifier = identifier
        self.handler = handler
    }

    public func schedule(identifier: String) {
        guard isAvailable else { return }
        guard registeredIdentifier == identifier || registeredIdentifier == nil else { return }
        scheduleCount += 1
    }

    public func fireHandler() async {
        await handler?()
    }

    public func setAvailable(_ available: Bool) {
        isAvailable = available
    }
}
