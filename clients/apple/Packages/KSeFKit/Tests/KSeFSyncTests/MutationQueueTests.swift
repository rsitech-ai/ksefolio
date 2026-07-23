import Foundation
import Testing

@testable import KSeFSync
import KSeFDomain
import KSeFTestSupport

private let demoOrg = OrganizationID(rawValue: "org-demo")
private let invoiceOne = InvoiceID(rawValue: "inv-1")

@Suite struct MutationQueueTests {
    @Test func queuedConfirmationNeverAppearsAsServerConfirmedBeforeResponse() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(behaviors: [.suspend])
        let queue = MutationQueue(store: store, submitter: submitter)

        let receipt = try await queue.enqueue(
            .confirmSuggestion(
                SuggestionMutationPayload(
                    suggestionID: "sug-1",
                    invoiceID: invoiceOne.rawValue,
                    expectedResourceVersion: "4"
                )
            ),
            organizationID: demoOrg
        )
        #expect(receipt.status == .queued)
        #expect(
            try await queue.projectedSettlementState(for: invoiceOne, organizationID: demoOrg)
                == .pendingConfirmation
        )

        let drainTask = Task {
            try await queue.drain(organizationID: demoOrg)
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await queue.state(receipt.id) == .submitting)
        #expect(
            try await queue.projectedSettlementState(for: invoiceOne, organizationID: demoOrg)
                == .pendingConfirmation
        )

        await submitter.resumeSuspended(with: .confirmed)
        _ = try await drainTask.value
        #expect(try await queue.state(receipt.id) == nil)
        #expect(
            try await queue.projectedSettlementState(for: invoiceOne, organizationID: demoOrg)
                == .idle
        )
    }

    @Test func versionConflictStopsAutomaticReplayAndPreservesUserIntent() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(
            behaviors: [.conflict(serverVersion: "5")]
        )
        let queue = MutationQueue(store: store, submitter: submitter)

        let receipt = try await queue.enqueue(
            .confirmSuggestion(
                SuggestionMutationPayload(
                    suggestionID: "sug-1",
                    invoiceID: invoiceOne.rawValue,
                    expectedResourceVersion: "4"
                )
            ),
            organizationID: demoOrg
        )
        _ = try await queue.drain(organizationID: demoOrg)

        #expect(try await queue.state(receipt.id) == .conflict)
        let conflict = try await queue.conflict(receipt.id)
        #expect(conflict?.serverVersion == "5")
        #expect(conflict?.expectedVersion == "4")
        #expect(try await queue.pendingCount(organizationID: demoOrg) == 1)
    }

    @Test func crashBetweenEnqueueAndSubmitResumesWithSameIdempotencyKey() async throws {
        let store = InMemoryPendingMutationStore()
        await store.setCrashOnMarkSubmitting(true)
        let submitter = ScriptedMutationSubmitter(behaviors: [.confirm])
        let queue = MutationQueue(store: store, submitter: submitter)

        let receipt = try await queue.enqueue(
            .rejectSuggestion(
                SuggestionMutationPayload(
                    suggestionID: "sug-2",
                    invoiceID: invoiceOne.rawValue,
                    expectedResourceVersion: "1",
                    reason: "duplicate"
                )
            ),
            organizationID: demoOrg
        )

        await #expect(throws: InMemoryPendingMutationStore.SimulatedCrash.self) {
            _ = try await queue.drain(organizationID: demoOrg)
        }
        #expect(try await queue.state(receipt.id) == .submitting)
        #expect(await submitter.submittedCount == 0)

        let outcome = try await queue.drain(organizationID: demoOrg)
        #expect(outcome.submitted == 1)
        #expect(try await queue.state(receipt.id) == nil)
        #expect(await submitter.submittedKeys == [receipt.idempotencyKey])
    }

    @Test func resumeDrainsQueuedThenFailedInOrder() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(
            behaviors: [
                .fail(retryable: true, code: "transport"),
                .confirm,
            ]
        )
        let queue = MutationQueue(store: store, submitter: submitter)

        let first = try await queue.enqueue(
            .localNote(LocalNoteMutationPayload(invoiceID: "inv-1", body: "note-a")),
            organizationID: demoOrg
        )
        try await Task.sleep(for: .milliseconds(5))
        let second = try await queue.enqueue(
            .manualSettlement(
                ManualSettlementMutationPayload(
                    invoiceID: "inv-1",
                    amount: "10.00",
                    currency: "PLN",
                    method: "cash",
                    expectedResourceVersion: "v1"
                )
            ),
            organizationID: demoOrg
        )

        var outcome = try await queue.drain(organizationID: demoOrg)
        #expect(outcome.submitted == 1)
        #expect(outcome.failures == 1)
        #expect(try await queue.state(first.id) == nil)
        #expect(try await queue.state(second.id) == .failed)

        outcome = try await queue.drain(organizationID: demoOrg)
        #expect(outcome.submitted == 1)
        #expect(try await queue.state(second.id) == nil)
        #expect(try await queue.pendingCount(organizationID: demoOrg) == 0)
    }

    @Test func localNoteAcceptedLocallyNeverClaimsServerSettlement() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(behaviors: [])
        let queue = MutationQueue(store: store, submitter: submitter)

        _ = try await queue.enqueue(
            .localNote(LocalNoteMutationPayload(invoiceID: invoiceOne.rawValue, body: "check IBAN")),
            organizationID: demoOrg
        )
        #expect(
            try await queue.projectedSettlementState(for: invoiceOne, organizationID: demoOrg)
                == .pendingLocalNote
        )
        let outcome = try await queue.drain(organizationID: demoOrg)
        #expect(outcome.submitted == 1)
        #expect(await store.savedLocalNotes().map(\.body) == ["check IBAN"])
        #expect(await submitter.submittedCount == 0)
        #expect(
            try await queue.projectedSettlementState(for: invoiceOne, organizationID: demoOrg)
                == .idle
        )
    }

    @Test func localNoteStorageFailureKeepsTheDraftRecoverable() async throws {
        let store = InMemoryPendingMutationStore()
        await store.setFailLocalNoteSaves(true)
        let submitter = ScriptedMutationSubmitter(behaviors: [])
        let queue = MutationQueue(store: store, submitter: submitter)
        let receipt = try await queue.enqueue(
            .localNote(LocalNoteMutationPayload(invoiceID: invoiceOne.rawValue, body: "retry me")),
            organizationID: demoOrg
        )

        do {
            _ = try await queue.drain(organizationID: demoOrg)
            Issue.record("expected local-note storage failure")
        } catch is InMemoryPendingMutationStore.LocalNoteSaveFailure {
            // Expected: the durable mutation remains retryable.
        }

        #expect(try await queue.state(receipt.id) == .submitting)
        #expect(try await queue.pendingCount(organizationID: demoOrg) == 1)
        #expect(await store.savedLocalNotes().isEmpty)

        await store.setFailLocalNoteSaves(false)
        let retry = try await queue.drain(organizationID: demoOrg)
        #expect(retry.submitted == 1)
        #expect(try await queue.state(receipt.id) == nil)
        #expect(await store.savedLocalNotes().map(\.body) == ["retry me"])
    }

    @Test func localNoteRetryWithSameIdempotencyKeyDoesNotDuplicateTheNote() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(behaviors: [])
        let queue = MutationQueue(store: store, submitter: submitter)
        let idempotencyKey = UUID()
        let command = MutationCommand.localNote(
            LocalNoteMutationPayload(invoiceID: invoiceOne.rawValue, body: "one durable note")
        )

        _ = try await queue.enqueue(
            command,
            organizationID: demoOrg,
            idempotencyKey: idempotencyKey
        )
        _ = try await queue.drain(organizationID: demoOrg)

        // Models a UI retry after a crash or uncertain first completion.
        _ = try await queue.enqueue(
            command,
            organizationID: demoOrg,
            idempotencyKey: idempotencyKey
        )
        _ = try await queue.drain(organizationID: demoOrg)

        #expect(await store.savedLocalNotes().map(\.body) == ["one durable note"])
        #expect(try await queue.pendingCount(organizationID: demoOrg) == 0)
    }
}

@Suite struct ConflictTests {
    @Test func conflictPreservesExpectedAndServerVersions() async throws {
        let store = InMemoryPendingMutationStore()
        let submitter = ScriptedMutationSubmitter(
            behaviors: [.conflict(serverVersion: "9")]
        )
        let queue = MutationQueue(store: store, submitter: submitter)
        let receipt = try await queue.enqueue(
            .manualSettlement(
                ManualSettlementMutationPayload(
                    invoiceID: "inv-9",
                    amount: "1.00",
                    currency: "PLN",
                    method: "cash",
                    expectedResourceVersion: "8"
                )
            ),
            organizationID: demoOrg
        )
        _ = try await queue.drain(organizationID: demoOrg)
        let conflict = try #require(await queue.conflict(receipt.id))
        #expect(conflict.expectedVersion == "8")
        #expect(conflict.serverVersion == "9")
        #expect(conflict.kind == .manualSettlement)
    }
}
