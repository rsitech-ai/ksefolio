import Foundation
import Testing

@testable import KSeFSync

@Suite struct BackoffPolicyTests {
    @Test func growsUntilMaximumWithoutJitter() {
        let policy = BackoffPolicy(
            initial: .milliseconds(100),
            maximum: .milliseconds(400),
            multiplier: 2,
            jitterFraction: 0
        )
        #expect(policy.delay(forAttempt: 1) == .milliseconds(100))
        #expect(policy.delay(forAttempt: 2) == .milliseconds(200))
        #expect(policy.delay(forAttempt: 3) == .milliseconds(400))
        #expect(policy.delay(forAttempt: 4) == .milliseconds(400))
    }
}

@Suite struct SSEWakeCoordinatorTests {
    @Test func marksAQuietSuccessfulStreamConnectedBeforeItsFirstHint() async throws {
        let transport = ScriptedSSEHintTransport(scripts: [
            .open(QuietStreamGate()),
        ])
        let states = StateCollector()
        let coordinator = SSEWakeCoordinator(
            transport: transport,
            onWake: {}
        )
        let observer = Task {
            for await state in await coordinator.transportStates {
                await states.append(state)
            }
        }

        await coordinator.start()
        try await waitUntil {
            await states.snapshot.contains(.connected)
        }

        #expect(await coordinator.state == .connected)
        await coordinator.stop()
        observer.cancel()
    }

    @Test func reconnectRunsAnImmediateCatchUpWithoutWaitingForAHint() async throws {
        let gate = QuietStreamGate()
        let transport = ScriptedSSEHintTransport(scripts: [
            .fail(ScriptedSSEHintTransport.Disconnect()),
            .open(gate),
        ])
        let clock = TestSleeper()
        let wakes = WakeCounter()
        let coordinator = SSEWakeCoordinator(
            transport: transport,
            backoff: BackoffPolicy(
                initial: .milliseconds(10),
                maximum: .milliseconds(10),
                jitterFraction: 0
            ),
            sleep: { try await clock.sleep(for: $0) },
            onWake: { await wakes.increment() }
        )

        await coordinator.start()
        await clock.waitUntilSleeping()
        #expect(await wakes.count == 1)

        await clock.resumeOne()
        try await waitUntil {
            let state = await coordinator.state
            let wakeCount = await wakes.count
            return state == .connected && wakeCount == 2
        }

        await coordinator.stop()
        await gate.finish()
    }

    @Test func reconnectsWithBackoffAndPollsCursorOnSSELoss() async throws {
        let transport = ScriptedSSEHintTransport(scripts: [
            .fail(ScriptedSSEHintTransport.Disconnect()),
            .hints([SSEHint(eventID: "e1")]),
        ])
        let clock = TestSleeper()
        let wakes = WakeCounter()
        let states = StateCollector()

        let coordinator = SSEWakeCoordinator(
            transport: transport,
            backoff: BackoffPolicy(
                initial: .milliseconds(50),
                maximum: .milliseconds(50),
                multiplier: 2,
                jitterFraction: 0
            ),
            pollInterval: .milliseconds(50),
            sleep: { try await clock.sleep(for: $0) },
            onWake: { await wakes.increment() }
        )

        let observer = Task {
            for await state in await coordinator.transportStates {
                await states.append(state)
            }
        }

        await coordinator.start()

        // First connect fails → degraded + immediate wake, then backoff sleep.
        await clock.waitUntilSleeping()
        #expect(await coordinator.state == .degradedPolling)
        #expect(await wakes.count == 1)

        // Finish backoff; second connect delivers a hint → wake + connected (briefly).
        await clock.resumeOne()
        try await waitUntil {
            let wakeCount = await wakes.count
            let seenConnected = await states.snapshot.contains(.connected)
            return wakeCount >= 2 && seenConnected
        }
        #expect(transport.connectCount == 2)

        await coordinator.stop()
        observer.cancel()
        let seen = await states.snapshot
        #expect(seen.contains(.degradedPolling))
        #expect(seen.contains(.connected))
    }

    @Test func pollsDuringLongBackoffSoClientsDoNotStall() async throws {
        let transport = ScriptedSSEHintTransport(scripts: [
            .fail(ScriptedSSEHintTransport.Disconnect()),
            .fail(ScriptedSSEHintTransport.Disconnect()),
        ])
        let clock = TestSleeper()
        let wakes = WakeCounter()

        let coordinator = SSEWakeCoordinator(
            transport: transport,
            backoff: BackoffPolicy(
                initial: .milliseconds(100),
                maximum: .milliseconds(100),
                multiplier: 2,
                jitterFraction: 0
            ),
            pollInterval: .milliseconds(40),
            sleep: { try await clock.sleep(for: $0) },
            onWake: { await wakes.increment() }
        )

        await coordinator.start()
        // Immediate wake on loss.
        await clock.waitUntilSleeping()
        #expect(await wakes.count == 1)

        // Two poll slices (40+40) then remaining 20 before reconnect attempt.
        await clock.resumeOne()
        await clock.waitUntilSleeping()
        #expect(await wakes.count == 2)
        await clock.resumeOne()
        await clock.waitUntilSleeping()
        #expect(await wakes.count == 3)
        await clock.resumeOne()
        // Second connect fails → another immediate wake, then backoff sleep.
        await clock.waitUntilSleeping()
        #expect(await wakes.count == 4)

        await coordinator.stop()
    }

    @Test func stopIsCancelableAndDoesNotWakeAfterStop() async throws {
        let transport = ScriptedSSEHintTransport(scripts: [
            .fail(ScriptedSSEHintTransport.Disconnect()),
        ])
        let clock = TestSleeper()
        let wakes = WakeCounter()

        let coordinator = SSEWakeCoordinator(
            transport: transport,
            backoff: BackoffPolicy(
                initial: .seconds(60),
                maximum: .seconds(60),
                jitterFraction: 0
            ),
            pollInterval: .seconds(60),
            sleep: { try await clock.sleep(for: $0) },
            onWake: { await wakes.increment() }
        )

        await coordinator.start()
        await clock.waitUntilSleeping()
        let wakesAfterLoss = await wakes.count
        await coordinator.stop()
        #expect(await coordinator.state == .stopped)
        await clock.resumeOne()
        // Give the run loop a tick; no further wakes after stop.
        try await Task.sleep(for: .milliseconds(20))
        #expect(await wakes.count == wakesAfterLoss)
    }
}

// MARK: - Doubles

private actor WakeCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

private actor StateCollector {
    private var values: [LiveSyncTransportState] = []
    func append(_ state: LiveSyncTransportState) { values.append(state) }
    var snapshot: [LiveSyncTransportState] { values }
}

/// Manual clock: `sleep` parks until `resumeOne`.
private actor TestSleeper {
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    func sleep(for _: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func waitUntilSleeping() async {
        while waiters.isEmpty {
            await Task.yield()
        }
    }

    func resumeOne() {
        guard !waiters.isEmpty else { return }
        waiters.removeFirst().resume()
    }
}

private final class ScriptedSSEHintTransport: SSEHintTransport, @unchecked Sendable {
    struct Disconnect: Error, Sendable {}

    enum Script: Sendable {
        case hints([SSEHint])
        case fail(Disconnect)
        case open(QuietStreamGate)
    }

    private let lock = NSLock()
    private var scripts: [Script]
    private var _connectCount = 0

    var connectCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _connectCount
    }

    init(scripts: [Script]) {
        self.scripts = scripts
    }

    func connect(lastEventID _: String?) async throws -> AsyncThrowingStream<SSEHint, Error> {
        let script = lock.withLock {
            _connectCount += 1
            if scripts.isEmpty {
                return Script.fail(Disconnect())
            }
            return scripts.removeFirst()
        }

        switch script {
        case .fail(let error):
            throw error
        case .hints(let hints):
            return AsyncThrowingStream { continuation in
                for hint in hints {
                    continuation.yield(hint)
                }
                continuation.finish()
            }
        case .open(let gate):
            return AsyncThrowingStream { continuation in
                let task = Task {
                    await gate.wait()
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}

private actor QuietStreamGate {
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

private func waitUntil(
    timeout: Duration = .seconds(5),
    _ condition: @Sendable () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        await Task.yield()
    }
    Issue.record("Condition not met before timeout")
}
