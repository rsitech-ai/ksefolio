import Foundation
import KSeFDomain

/// Durable offline mutation status (design §19.4).
///
/// `serverConfirmed` is never stored — successful submits are deleted from the
/// queue so UI cannot treat a local row as settlement truth.
public enum PendingMutationStatus: String, Sendable, Codable, Equatable {
    case queued
    case submitting
    case failed
    case conflict
}

/// Offline-queueable actions. Reverse settlement / policy changes stay online-only.
public enum PendingMutationKind: String, Sendable, Codable, Equatable {
    case confirmSuggestion
    case rejectSuggestion
    case manualSettlement
    case splitAllocation
    case combineAllocation
    case classifyBankTransaction
    case localNote
}

/// Wire payload for `manualSettlement` rows (Decimal amount string only).
public struct ManualSettlementMutationPayload: Sendable, Codable, Equatable {
    public let invoiceID: String
    public let amount: String
    public let currency: String
    public let method: String
    public let note: String?
    public let expectedResourceVersion: String
    public let allowOverpayment: Bool?
    public init(invoiceID: String, amount: String, currency: String, method: String, note: String? = nil, expectedResourceVersion: String, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.amount = amount; self.currency = currency; self.method = method
        self.note = note; self.expectedResourceVersion = expectedResourceVersion; self.allowOverpayment = allowOverpayment
    }
}

/// One line in a queued split allocation.
public struct SplitAllocationLinePayload: Sendable, Codable, Equatable {
    public let invoiceID: String
    public let amount: String
    public let expectedResourceVersion: String
    public let allowOverpayment: Bool?
    public init(invoiceID: String, amount: String, expectedResourceVersion: String, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.amount = amount; self.expectedResourceVersion = expectedResourceVersion; self.allowOverpayment = allowOverpayment
    }
}

/// Wire payload for `splitAllocation` rows (Decimal amount strings only).
public struct SplitAllocationMutationPayload: Sendable, Codable, Equatable {
    public let bankTransactionID: String
    public let currency: String
    public let expectedBankTransactionResourceVersion: String
    public let lines: [SplitAllocationLinePayload]
    public let note: String?

    public init(
        bankTransactionID: String,
        currency: String,
        expectedBankTransactionResourceVersion: String,
        lines: [SplitAllocationLinePayload],
        note: String? = nil
    ) {
        self.bankTransactionID = bankTransactionID
        self.currency = currency
        self.expectedBankTransactionResourceVersion = expectedBankTransactionResourceVersion
        self.lines = lines
        self.note = note
    }
}


/// One bank source in a queued many-to-one allocation.
public struct CombineAllocationSourcePayload: Sendable, Codable, Equatable {
    public let bankTransactionID: String
    public let amount: String
    public let expectedResourceVersion: String

    public init(bankTransactionID: String, amount: String, expectedResourceVersion: String) {
        self.bankTransactionID = bankTransactionID
        self.amount = amount
        self.expectedResourceVersion = expectedResourceVersion
    }
}

/// Wire payload for `combineAllocation` rows (Decimal amount strings only).
public struct CombineAllocationMutationPayload: Sendable, Codable, Equatable {
    public let invoiceID: String
    public let currency: String
    public let expectedInvoiceResourceVersion: String
    public let sources: [CombineAllocationSourcePayload]
    public let note: String?
    public let allowOverpayment: Bool?
    public init(invoiceID: String, currency: String, expectedInvoiceResourceVersion: String, sources: [CombineAllocationSourcePayload], note: String? = nil, allowOverpayment: Bool = false) {
        self.invoiceID = invoiceID; self.currency = currency; self.expectedInvoiceResourceVersion = expectedInvoiceResourceVersion
        self.sources = sources; self.note = note; self.allowOverpayment = allowOverpayment
    }
}


/// Wire payload for `classifyBankTransaction` rows.
public struct ClassifyBankTransactionMutationPayload: Sendable, Codable, Equatable {
    public let bankTransactionID: String
    public let reason: String
    public let note: String?
    public let expectedResourceVersion: String
    public init(bankTransactionID: String, reason: String, note: String? = nil, expectedResourceVersion: String) {
        self.bankTransactionID = bankTransactionID
        self.reason = reason
        self.note = note
        self.expectedResourceVersion = expectedResourceVersion
    }
}

/// Wire payload for suggestion confirm/reject.
public struct SuggestionMutationPayload: Sendable, Codable, Equatable {
    public let suggestionID: String
    public let invoiceID: String
    public let expectedResourceVersion: String
    public let reason: String?
    /// Optional confirm amount (Decimal wire string) for partial payment.
    public let amount: String?
    public let currency: String?

    public init(
        suggestionID: String,
        invoiceID: String,
        expectedResourceVersion: String,
        reason: String? = nil,
        amount: String? = nil,
        currency: String? = nil
    ) {
        self.suggestionID = suggestionID
        self.invoiceID = invoiceID
        self.expectedResourceVersion = expectedResourceVersion
        self.reason = reason
        self.amount = amount
        self.currency = currency
    }
}

/// Wire payload for a local note draft (never financial truth).
public struct LocalNoteMutationPayload: Sendable, Codable, Equatable {
    public let invoiceID: String
    public let body: String

    public init(invoiceID: String, body: String) {
        self.invoiceID = invoiceID
        self.body = body
    }
}

/// One durable pending action row.
public struct PendingMutation: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let organizationID: OrganizationID
    public let kind: PendingMutationKind
    public let payload: Data
    public let idempotencyKey: UUID
    public let expectedResourceVersion: String?
    public let createdAt: Date
    public var status: PendingMutationStatus
    public var attemptCount: Int
    public var lastErrorCode: String?

    public init(
        id: UUID = UUID(),
        organizationID: OrganizationID,
        kind: PendingMutationKind,
        payload: Data,
        idempotencyKey: UUID = UUID(),
        expectedResourceVersion: String? = nil,
        createdAt: Date = Date(),
        status: PendingMutationStatus = .queued,
        attemptCount: Int = 0,
        lastErrorCode: String? = nil
    ) {
        self.id = id
        self.organizationID = organizationID
        self.kind = kind
        self.payload = payload
        self.idempotencyKey = idempotencyKey
        self.expectedResourceVersion = expectedResourceVersion
        self.createdAt = createdAt
        self.status = status
        self.attemptCount = attemptCount
        self.lastErrorCode = lastErrorCode
    }
}

/// Commands accepted by `MutationQueue.enqueue`.
public enum MutationCommand: Sendable, Equatable {
    case confirmSuggestion(SuggestionMutationPayload)
    case rejectSuggestion(SuggestionMutationPayload)
    case manualSettlement(ManualSettlementMutationPayload)
    case splitAllocation(SplitAllocationMutationPayload)
    case combineAllocation(CombineAllocationMutationPayload)
    case classifyBankTransaction(ClassifyBankTransactionMutationPayload)
    case localNote(LocalNoteMutationPayload)

    public var kind: PendingMutationKind {
        switch self {
        case .confirmSuggestion: .confirmSuggestion
        case .rejectSuggestion: .rejectSuggestion
        case .manualSettlement: .manualSettlement
        case .splitAllocation: .splitAllocation
        case .combineAllocation: .combineAllocation
        case .classifyBankTransaction: .classifyBankTransaction
        case .localNote: .localNote
        }
    }

    public var expectedResourceVersion: String? {
        switch self {
        case .confirmSuggestion(let p), .rejectSuggestion(let p):
            p.expectedResourceVersion
        case .manualSettlement(let p):
            p.expectedResourceVersion
        case .splitAllocation(let p):
            p.expectedBankTransactionResourceVersion
        case .combineAllocation(let p):
            p.expectedInvoiceResourceVersion
        case .classifyBankTransaction(let p):
            p.expectedResourceVersion
        case .localNote:
            nil
        }
    }

    public func encodePayload() throws -> Data {
        let encoder = JSONEncoder()
        switch self {
        case .confirmSuggestion(let p), .rejectSuggestion(let p):
            return try encoder.encode(p)
        case .manualSettlement(let p):
            return try encoder.encode(p)
        case .splitAllocation(let p):
            return try encoder.encode(p)
        case .combineAllocation(let p):
            return try encoder.encode(p)
        case .classifyBankTransaction(let p):
            return try encoder.encode(p)
        case .localNote(let p):
            return try encoder.encode(p)
        }
    }
}

/// UI projection: local intent is pending, never server settlement state.
public enum ProjectedSettlementState: Sendable, Equatable {
    case idle
    case pendingConfirmation
    case pendingManualSettlement
    case pendingLocalNote
}

/// Result of submitting one mutation to the network (or local-note sink).
public enum MutationSubmitResult: Sendable, Equatable {
    case confirmed
    case conflict(serverVersion: String?)
    case failed(retryable: Bool, code: String?)
}

/// Durable store for pending actions (encrypted GRDB in production).
public protocol PendingMutationStore: Sendable {
    func insert(_ mutation: PendingMutation) async throws
    func update(_ mutation: PendingMutation) async throws
    func delete(id: UUID) async throws
    func mutation(id: UUID) async throws -> PendingMutation?
    func drainable(organizationID: OrganizationID) async throws -> [PendingMutation]
    func pendingCount(organizationID: OrganizationID) async throws -> Int
    func mutations(organizationID: OrganizationID) async throws -> [PendingMutation]
    func acceptLocalNote(
        idempotencyKey: UUID,
        organizationID: OrganizationID,
        invoiceID: InvoiceID,
        body: String,
        createdAt: Date
    ) async throws
}

/// Submits network mutations. Local notes are handled by the queue + store.
public protocol MutationSubmitting: Sendable {
    func submit(_ mutation: PendingMutation) async throws -> MutationSubmitResult
}

public struct MutationDrainOutcome: Sendable, Equatable {
    public let submitted: Int
    public let conflicts: Int
    public let failures: Int
    public let remaining: Int

    public init(submitted: Int, conflicts: Int, failures: Int, remaining: Int) {
        self.submitted = submitted
        self.conflicts = conflicts
        self.failures = failures
        self.remaining = remaining
    }
}
