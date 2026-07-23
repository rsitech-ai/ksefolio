import Foundation
import Testing

@testable import KSeFAppSupport

private actor SuspendedOrganizationStep<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    private(set) var callCount = 0

    func call() async -> Value {
        callCount += 1
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilCalled() async {
        while callCount == 0 {
            await Task.yield()
        }
    }

    func resume(returning value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@MainActor
private final class OrganizationLifecycleFixture {
    var generation: UInt64 = 0

    func invalidate() {
        generation &+= 1
    }
}

private enum OrganizationOperationFixtureError: Error {
    case failed
}

@Suite(.serialized)
struct OrganizationScopedOperationTests {
    @MainActor
    @Test
    func readDiscardsResponseAfterOrganizationSwitch() async {
        let step = SuspendedOrganizationStep<Int>()
        let lifecycle = OrganizationLifecycleFixture()
        let generation = lifecycle.generation

        let task = Task {
            try await OrganizationScopedOperation.runRead(
                perform: { await step.call() },
                isCurrent: { lifecycle.generation == generation },
                secureWipe: {
                    Issue.record("Organization switch must not trigger secure wipe")
                }
            )
        }

        await step.waitUntilCalled()
        lifecycle.invalidate()
        await step.resume(returning: 42)

        do {
            _ = try await task.value
            Issue.record("Expected stale read cancellation")
        } catch is CancellationError {
            // Expected: a read response from the previous organization is stale.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @MainActor
    @Test
    func readDiscardsFailureAfterOrganizationSwitch() async {
        let step = SuspendedOrganizationStep<Void>()
        let lifecycle = OrganizationLifecycleFixture()
        let generation = lifecycle.generation

        let task = Task {
            try await OrganizationScopedOperation.runRead(
                perform: {
                    await step.call()
                    throw OrganizationOperationFixtureError.failed
                },
                isCurrent: { lifecycle.generation == generation },
                secureWipe: {
                    Issue.record("Organization switch must not trigger secure wipe")
                }
            )
        }

        await step.waitUntilCalled()
        lifecycle.invalidate()
        await step.resume(returning: ())

        do {
            _ = try await task.value
            Issue.record("Expected stale read cancellation")
        } catch is CancellationError {
            // Expected: an error from the previous organization is stale too.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @MainActor
    @Test
    func mutationReturnsCommittedResponseAfterOrganizationSwitch() async throws {
        let step = SuspendedOrganizationStep<Int>()
        let lifecycle = OrganizationLifecycleFixture()
        let generation = lifecycle.generation

        let task = Task {
            try await OrganizationScopedOperation.runMutation(
                perform: { await step.call() },
                isCurrent: { lifecycle.generation == generation },
                secureWipe: {
                    Issue.record("Organization switch must not trigger secure wipe")
                }
            )
        }

        await step.waitUntilCalled()
        lifecycle.invalidate()
        await step.resume(returning: 42)
        let result = try await task.value

        #expect(result.output == 42)
        #expect(!result.isCurrentOrganization)
    }

    @MainActor
    @Test
    func mutationDiscardsFailureAfterOrganizationSwitch() async {
        let step = SuspendedOrganizationStep<Void>()
        let lifecycle = OrganizationLifecycleFixture()
        let generation = lifecycle.generation

        let task = Task {
            try await OrganizationScopedOperation.runMutation(
                perform: {
                    await step.call()
                    throw OrganizationOperationFixtureError.failed
                },
                isCurrent: { lifecycle.generation == generation },
                secureWipe: {
                    Issue.record("Organization switch must not trigger secure wipe")
                }
            )
        }

        await step.waitUntilCalled()
        lifecycle.invalidate()
        await step.resume(returning: ())

        do {
            _ = try await task.value
            Issue.record("Expected stale mutation failure cancellation")
        } catch is CancellationError {
            // Expected: only acknowledged mutations survive an org switch.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @MainActor
    @Test
    func queuedActionRejectsOrganizationSwitchDuringAuthorization() async {
        let step = SuspendedOrganizationStep<Void>()
        let lifecycle = OrganizationLifecycleFixture()
        let generation = lifecycle.generation
        var reachedEnqueue = false

        let task = Task {
            try await OrganizationScopedQueueAuthorization.run(
                authorize: { await step.call() },
                isCurrent: { lifecycle.generation == generation }
            )
            reachedEnqueue = true
        }

        await step.waitUntilCalled()
        lifecycle.invalidate()
        await step.resume(returning: ())

        do {
            try await task.value
            Issue.record("Expected stale queued-action cancellation")
        } catch is CancellationError {
            // Expected: authorization cannot carry authority across organizations.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(!reachedEnqueue)
    }

    @MainActor
    @Test
    func successfulAccountDeletionWipesEvenWhenTaskWasCancelledInFlight() async throws {
        let step = SuspendedOrganizationStep<String>()
        var wipeCalls = 0

        let task = Task {
            try await AccountDeletionOperation.run(
                authorize: {},
                perform: { await step.call() },
                secureWipe: { wipeCalls += 1 }
            )
        }

        await step.waitUntilCalled()
        task.cancel()
        await step.resume(returning: "recorded")
        let result = try await task.value

        #expect(result == "recorded")
        #expect(wipeCalls == 1)
    }
}
