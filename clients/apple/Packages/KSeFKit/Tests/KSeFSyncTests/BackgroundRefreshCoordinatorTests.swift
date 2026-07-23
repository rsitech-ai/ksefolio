import Foundation
import Testing

@testable import KSeFSync
import KSeFDomain
import KSeFTestSupport

@Suite struct BackgroundRefreshCoordinatorTests {
    @Test func performCompletesWhenWorkFinishes() async {
        let started = Mutex(false)
        let coordinator = BackgroundRefreshCoordinator {
            started.withLock { $0 = true }
        }
        let outcome = await coordinator.perform()
        #expect(outcome == .completed)
        #expect(started.withLock { $0 })
    }

    @Test func expirationCancelsInFlightWorkAndPreservesOutcome() async {
        let entered = Mutex(false)
        let coordinator = BackgroundRefreshCoordinator {
            entered.withLock { $0 = true }
            // Suspend until cancelled — mirrors a long delta page fetch.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        let performTask = Task { await coordinator.perform() }
        // Wait until work has started, then expire.
        for _ in 0..<50 {
            if entered.withLock({ $0 }) { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(entered.withLock { $0 })
        await coordinator.expire()
        let outcome = await performTask.value
        #expect(outcome == .cancelledOnExpiration)
    }

    @Test func concurrentPerformCoalescesToOnePass() async {
        let runs = Mutex(0)
        let coordinator = BackgroundRefreshCoordinator {
            runs.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(40))
        }
        async let a = coordinator.perform()
        async let b = coordinator.perform()
        let (oa, ob) = await (a, b)
        #expect(oa == .completed)
        #expect(ob == .completed)
        #expect(runs.withLock { $0 } == 1)
    }

    @Test func mockSchedulerRegistersAndFiresHandler() async {
        let scheduler = MockBackgroundRefreshScheduler()
        let fired = Mutex(false)
        scheduler.register(identifier: BackgroundRefreshIdentifier.appRefresh) {
            fired.withLock { $0 = true }
        }
        scheduler.schedule(identifier: BackgroundRefreshIdentifier.appRefresh)
        #expect(scheduler.registeredIdentifier == BackgroundRefreshIdentifier.appRefresh)
        #expect(scheduler.scheduleCount == 1)
        await scheduler.fireHandler()
        #expect(fired.withLock { $0 })
    }

    @Test func mockSchedulerNoOpsWhenUnavailable() async {
        let scheduler = MockBackgroundRefreshScheduler(isAvailable: false)
        let fired = Mutex(false)
        scheduler.register(identifier: BackgroundRefreshIdentifier.appRefresh) {
            fired.withLock { $0 = true }
        }
        scheduler.schedule(identifier: BackgroundRefreshIdentifier.appRefresh)
        #expect(scheduler.registeredIdentifier == nil)
        #expect(scheduler.scheduleCount == 0)
        await scheduler.fireHandler()
        #expect(!fired.withLock { $0 })
    }

    @Test func expirationLeavesCommittedCursorIntact() async throws {
        let demoOrg = OrganizationID(rawValue: "org-bg")
        let feed = ScriptedChangeFeed(allChanges: SyntheticFixtures.changes(count: 250))
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store, pageLimit: 100)

        let first = try await engine.synchronize(organizationID: demoOrg)
        #expect(first.cursor == "250")

        let cursorBefore = await store.cursors[demoOrg.rawValue]
        let coordinator = BackgroundRefreshCoordinator {
            try? await Task.sleep(for: .milliseconds(200))
        }
        let performTask = Task { await coordinator.perform() }
        try? await Task.sleep(for: .milliseconds(20))
        await coordinator.expire()
        #expect(await performTask.value == .cancelledOnExpiration)
        #expect(await store.cursors[demoOrg.rawValue] == cursorBefore)
    }
}

/// Tiny mutex for test counters (avoids importing Synchronization in Sync tests).
private final class Mutex<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
