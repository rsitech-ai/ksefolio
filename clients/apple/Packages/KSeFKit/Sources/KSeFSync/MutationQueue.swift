import Foundation
import KSeFDomain

/// Durable offline mutation queue (design §19.4).
///
/// Invariants:
/// - Enqueue persists before any network call (crash-safe).
/// - Financial mutations are never treated as server-confirmed until ack.
/// - Drain replays in `createdAt` order with the stored idempotency key.
/// - 409 conflicts stop automatic replay for that row; no last-write-wins.
public actor MutationQueue {
    private let store: any PendingMutationStore
    private let submitter: any MutationSubmitting
    private var draining = false

    public init(store: any PendingMutationStore, submitter: any MutationSubmitting) {
        self.store = store
        self.submitter = submitter
    }

    @discardableResult
    public func enqueue(
        _ command: MutationCommand,
        organizationID: OrganizationID,
        idempotencyKey: UUID = UUID()
    ) async throws -> PendingMutation {
        let mutation = PendingMutation(
            organizationID: organizationID,
            kind: command.kind,
            payload: try command.encodePayload(),
            idempotencyKey: idempotencyKey,
            expectedResourceVersion: command.expectedResourceVersion,
            status: .queued
        )
        try await store.insert(mutation)
        return mutation
    }

    public func state(_ id: UUID) async throws -> PendingMutationStatus? {
        try await store.mutation(id: id)?.status
    }

    public func conflict(_ id: UUID) async throws -> ResourceConflict? {
        guard let mutation = try await store.mutation(id: id),
              mutation.status == .conflict
        else { return nil }
        var serverVersion: String?
        if let code = mutation.lastErrorCode, code.hasPrefix("conflict:") {
            serverVersion = String(code.dropFirst("conflict:".count))
        }
        return ResourceConflict(
            mutationID: mutation.id,
            kind: mutation.kind,
            expectedVersion: mutation.expectedResourceVersion,
            serverVersion: serverVersion,
            message: mutation.lastErrorCode ?? "resource.versionConflict"
        )
    }

    public func pendingCount(organizationID: OrganizationID) async throws -> Int {
        try await store.pendingCount(organizationID: organizationID)
    }

    public func all(organizationID: OrganizationID) async throws -> [PendingMutation] {
        try await store.mutations(organizationID: organizationID)
    }

    public func projectedSettlementState(
        for invoiceID: InvoiceID,
        organizationID: OrganizationID
    ) async throws -> ProjectedSettlementState {
        let rows = try await store.mutations(organizationID: organizationID)
        let open = rows.filter {
            $0.status == .queued || $0.status == .submitting || $0.status == .failed
                || $0.status == .conflict
        }
        for row in open {
            switch row.kind {
            case .confirmSuggestion:
                if let payload = suggestionPayload(row),
                   payload.invoiceID == invoiceID.rawValue
                {
                    return .pendingConfirmation
                }
            case .rejectSuggestion:
                continue
            case .manualSettlement:
                if let payload = manualPayload(row),
                   payload.invoiceID == invoiceID.rawValue
                {
                    return .pendingManualSettlement
                }
            case .splitAllocation:
                // ponytail: invoice-level badge stays idle; bank-tx pending tracked in AppEnvironment.
                continue
            case .combineAllocation:
                if let payload = try? JSONDecoder().decode(
                    CombineAllocationMutationPayload.self, from: row.payload
                ), payload.invoiceID == invoiceID.rawValue {
                    return .pendingManualSettlement
                }
            case .classifyBankTransaction:
                continue
            case .localNote:
                if let payload = notePayload(row),
                   payload.invoiceID == invoiceID.rawValue
                {
                    return .pendingLocalNote
                }
            }
        }
        return .idle
    }

    public func discard(_ id: UUID) async throws {
        try await store.delete(id: id)
    }

    @discardableResult
    public func drain(organizationID: OrganizationID) async throws -> MutationDrainOutcome {
        guard !draining else {
            let remaining = try await store.pendingCount(organizationID: organizationID)
            return MutationDrainOutcome(
                submitted: 0, conflicts: 0, failures: 0, remaining: remaining
            )
        }
        draining = true
        defer { draining = false }

        var submitted = 0
        var conflicts = 0
        var failures = 0

        let rows = try await store.drainable(organizationID: organizationID)
        for var mutation in rows {
            try Task.checkCancellation()
            mutation.status = .submitting
            mutation.attemptCount += 1
            mutation.lastErrorCode = nil
            try await store.update(mutation)

            let result: MutationSubmitResult
            if mutation.kind == .localNote {
                result = try await submitLocalNote(mutation)
            } else {
                result = try await submitter.submit(mutation)
            }

            switch result {
            case .confirmed:
                try await store.delete(id: mutation.id)
                submitted += 1
            case .conflict(let serverVersion):
                mutation.status = .conflict
                mutation.lastErrorCode = serverVersion.map { "conflict:\($0)" }
                    ?? "resource.versionConflict"
                try await store.update(mutation)
                conflicts += 1
            case .failed(let retryable, let code):
                mutation.status = .failed
                mutation.lastErrorCode = code
                try await store.update(mutation)
                failures += 1
                if !retryable {
                    continue
                }
                break
            }
        }

        let remaining = try await store.pendingCount(organizationID: organizationID)
        return MutationDrainOutcome(
            submitted: submitted,
            conflicts: conflicts,
            failures: failures,
            remaining: remaining
        )
    }

    private func submitLocalNote(_ mutation: PendingMutation) async throws -> MutationSubmitResult {
        guard let payload = notePayload(mutation) else {
            return .failed(retryable: false, code: "invalidLocalNotePayload")
        }
        let body = payload.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            return .failed(retryable: false, code: "emptyLocalNote")
        }
        try await store.acceptLocalNote(
            idempotencyKey: mutation.idempotencyKey,
            organizationID: mutation.organizationID,
            invoiceID: InvoiceID(rawValue: payload.invoiceID),
            body: body,
            createdAt: mutation.createdAt
        )
        return .confirmed
    }

    private func suggestionPayload(_ mutation: PendingMutation) -> SuggestionMutationPayload? {
        try? JSONDecoder().decode(SuggestionMutationPayload.self, from: mutation.payload)
    }

    private func manualPayload(_ mutation: PendingMutation) -> ManualSettlementMutationPayload? {
        try? JSONDecoder().decode(ManualSettlementMutationPayload.self, from: mutation.payload)
    }

    private func notePayload(_ mutation: PendingMutation) -> LocalNoteMutationPayload? {
        try? JSONDecoder().decode(LocalNoteMutationPayload.self, from: mutation.payload)
    }
}
