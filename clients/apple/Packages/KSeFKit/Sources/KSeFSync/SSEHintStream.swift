import Foundation

/// Opaque SSE wake-up hint. Never a source of truth — only triggers a durable
/// cursor pull via `ClientSyncEngine.synchronize`.
public struct SSEHint: Sendable, Equatable {
    public let eventID: String
    public let kind: String

    public init(eventID: String, kind: String = "hint") {
        self.eventID = eventID
        self.kind = kind
    }
}

/// Opens an SSE stream that yields wake-up hints until disconnect or error.
public protocol SSEHintTransport: Sendable {
    /// Opens the authenticated stream. Returning successfully means the
    /// transport handshake completed, even when no domain hint has arrived.
    func connect(lastEventID: String?) async throws -> AsyncThrowingStream<SSEHint, Error>
}

/// Live transport health for ops / sync indicators.
public enum LiveSyncTransportState: Sendable, Equatable {
    case idle
    case connected
    /// SSE lost; durable change-cursor poll is active until reconnect.
    case degradedPolling
    case stopped
}

/// Keeps a live SSE subscription, reconnects with bounded backoff, and falls
/// back to periodic cursor-poll wakes so clients never stall without events.
///
/// Invariants:
/// - SSE never writes financial records.
/// - Every wake invokes `onWake`, which must run durable `synchronize`
///   (change cursor is authority). MutationQueue drain stays in that path.
/// - Backoff resets after a successful SSE transport handshake.
public actor SSEWakeCoordinator {
    public typealias WakeHandler = @Sendable () async -> Void
    public typealias Sleeper = @Sendable (Duration) async throws -> Void

    private let transport: any SSEHintTransport
    private let backoff: BackoffPolicy
    private let pollInterval: Duration
    private let onWake: WakeHandler
    private let sleep: Sleeper

    private var runTask: Task<Void, Never>?
    private var currentState: LiveSyncTransportState = .idle
    private var stateContinuations: [UUID: AsyncStream<LiveSyncTransportState>.Continuation] = [:]
    private var lastEventID: String?

    public init(
        transport: any SSEHintTransport,
        backoff: BackoffPolicy = BackoffPolicy(),
        pollInterval: Duration = .seconds(15),
        sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
        onWake: @escaping WakeHandler
    ) {
        self.transport = transport
        self.backoff = backoff
        self.pollInterval = pollInterval
        self.sleep = sleep
        self.onWake = onWake
    }

    public var transportStates: AsyncStream<LiveSyncTransportState> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.yield(currentState)
            stateContinuations[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeContinuation(id) }
            }
        }
    }

    public var state: LiveSyncTransportState { currentState }

    public func start() {
        guard runTask == nil else { return }
        runTask = Task { await self.run() }
    }

    public func stop() {
        runTask?.cancel()
        runTask = nil
        transition(to: .stopped)
    }

    private func run() async {
        var attempt = 0
        while !Task.isCancelled {
            do {
                let stream = try await transport.connect(lastEventID: lastEventID)
                let isRecovery = currentState == .degradedPolling || attempt > 0
                transition(to: .connected)
                attempt = 0
                // A restored transport may stay quiet indefinitely. Pull the
                // durable cursor immediately so stale failure state clears and
                // changes written during the outage are not delayed.
                if isRecovery {
                    await onWake()
                }
                for try await hint in stream {
                    try Task.checkCancellation()
                    lastEventID = hint.eventID
                    await onWake()
                }
                // Clean stream end — treat as loss and reconnect.
                attempt += 1
            } catch is CancellationError {
                break
            } catch {
                if Task.isCancelled { break }
                attempt += 1
            }

            guard !Task.isCancelled else { break }
            transition(to: .degradedPolling)
            // Immediate cursor poll so we never wait solely on SSE.
            await onWake()
            await sleepWithPolling(backoff.delay(forAttempt: attempt))
        }
        if currentState != .stopped {
            transition(to: .stopped)
        }
        runTask = nil
    }

    /// Sleep `total` while issuing poll wakes every `pollInterval`.
    private func sleepWithPolling(_ total: Duration) async {
        var waited: Duration = .zero
        while waited < total && !Task.isCancelled {
            let remaining = total - waited
            let slice = remaining < pollInterval ? remaining : pollInterval
            do {
                try await sleep(slice)
            } catch {
                return
            }
            waited += slice
            if waited < total && !Task.isCancelled {
                await onWake()
            }
        }
    }

    private func transition(to newState: LiveSyncTransportState) {
        currentState = newState
        for continuation in stateContinuations.values {
            continuation.yield(newState)
        }
    }

    private func removeContinuation(_ id: UUID) {
        stateContinuations[id] = nil
    }
}
