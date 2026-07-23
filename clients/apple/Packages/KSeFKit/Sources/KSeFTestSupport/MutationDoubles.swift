import Foundation
import KSeFDomain
import KSeFSync

/// In-memory pending-action store for MutationQueue tests.
public actor InMemoryPendingMutationStore: PendingMutationStore {
    public struct SimulatedCrash: Error, Equatable {
        public init() {}
    }
    public struct LocalNoteSaveFailure: Error, Equatable {
        public init() {}
    }

    private var rows: [UUID: PendingMutation] = [:]
    private var localNotes: [(organizationID: String, invoiceID: String, body: String, createdAt: Date)] = []
    private var acceptedLocalNoteIDs: Set<UUID> = []
    public var crashOnMarkSubmitting = false
    private var failLocalNoteSaves = false

    public init() {}

    public func setCrashOnMarkSubmitting(_ value: Bool) {
        crashOnMarkSubmitting = value
    }

    public func setFailLocalNoteSaves(_ value: Bool) {
        failLocalNoteSaves = value
    }

    public func insert(_ mutation: PendingMutation) async throws {
        rows[mutation.id] = mutation
    }

    public func update(_ mutation: PendingMutation) async throws {
        if crashOnMarkSubmitting, mutation.status == .submitting {
            crashOnMarkSubmitting = false
            rows[mutation.id] = mutation
            throw SimulatedCrash()
        }
        rows[mutation.id] = mutation
    }

    public func delete(id: UUID) async throws {
        rows[id] = nil
    }

    public func mutation(id: UUID) async throws -> PendingMutation? {
        rows[id]
    }

    public func drainable(organizationID: OrganizationID) async throws -> [PendingMutation] {
        rows.values
            .filter {
                $0.organizationID == organizationID
                    && [.queued, .submitting, .failed].contains($0.status)
            }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    public func pendingCount(organizationID: OrganizationID) async throws -> Int {
        rows.values.filter {
            $0.organizationID == organizationID
                && [.queued, .submitting, .failed, .conflict].contains($0.status)
        }.count
    }

    public func mutations(organizationID: OrganizationID) async throws -> [PendingMutation] {
        rows.values
            .filter { $0.organizationID == organizationID }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    public func acceptLocalNote(
        idempotencyKey: UUID,
        organizationID: OrganizationID,
        invoiceID: InvoiceID,
        body: String,
        createdAt: Date
    ) async throws {
        if failLocalNoteSaves {
            throw LocalNoteSaveFailure()
        }
        guard acceptedLocalNoteIDs.insert(idempotencyKey).inserted else {
            return
        }
        localNotes.append(
            (
                organizationID: organizationID.rawValue,
                invoiceID: invoiceID.rawValue,
                body: body,
                createdAt: createdAt
            )
        )
    }

    public func savedLocalNotes() -> [(organizationID: String, invoiceID: String, body: String)] {
        localNotes.map { ($0.organizationID, $0.invoiceID, $0.body) }
    }
}

/// Scripted submitter for MutationQueue tests.
public actor ScriptedMutationSubmitter: MutationSubmitting {
    public enum Behavior: Sendable {
        case confirm
        case conflict(serverVersion: String)
        case fail(retryable: Bool, code: String?)
        case suspend
    }

    private var behaviors: [Behavior]
    public private(set) var submittedKeys: [UUID] = []
    public private(set) var submittedCount = 0
    private var suspendContinuations: [CheckedContinuation<MutationSubmitResult, Never>] = []

    public init(behaviors: [Behavior]) {
        self.behaviors = behaviors
    }

    public func submit(_ mutation: PendingMutation) async throws -> MutationSubmitResult {
        submittedKeys.append(mutation.idempotencyKey)
        submittedCount += 1
        let behavior = behaviors.isEmpty ? .confirm : behaviors.removeFirst()
        switch behavior {
        case .confirm:
            return .confirmed
        case .conflict(let version):
            return .conflict(serverVersion: version)
        case .fail(let retryable, let code):
            return .failed(retryable: retryable, code: code)
        case .suspend:
            return await withCheckedContinuation { continuation in
                suspendContinuations.append(continuation)
            }
        }
    }

    public func resumeSuspended(with result: MutationSubmitResult) {
        guard !suspendContinuations.isEmpty else { return }
        let continuation = suspendContinuations.removeFirst()
        continuation.resume(returning: result)
    }
}
