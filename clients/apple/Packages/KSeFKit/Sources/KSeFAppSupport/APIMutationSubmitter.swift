import Foundation
import KSeFAPI
import KSeFDomain
import KSeFSync

/// Converts network-submission errors into queue outcomes while preserving
/// session-control errors that the app must handle with a reset or secure wipe.
///
/// Pending mutations survive relaunch, so persisting `String(describing:)`
/// would turn transport internals into durable local data and a future UI leak.
enum MutationSubmissionFailure {
    static func result(for error: Error) throws -> MutationSubmitResult {
        if let sessionError = error as? SessionError {
            throw sessionError
        }
        if error is DecodingError {
            return .failed(retryable: true, code: "invalidData")
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .problem(let problem) where problem.requiresSecureWipe:
                throw apiError
            case .problem(let problem) where problem.isVersionConflict:
                return .conflict(serverVersion: nil)
            case .problem(let problem):
                return .failed(
                    retryable: problem.status >= 500 || problem.status == 429,
                    code: problem.code
                )
            case .transport:
                return .failed(retryable: true, code: "transport")
            case .invalidResponse:
                return .failed(retryable: true, code: "invalidResponse")
            }
        }
        if error is URLError || (error as NSError).domain == NSURLErrorDomain {
            return .failed(retryable: true, code: "transport")
        }
        return .failed(retryable: true, code: "unexpectedMutationFailure")
    }
}

/// Submits queued network mutations through `KSeFAPIClient` with durable
/// idempotency keys. Local notes are handled by `MutationQueue` + store.
public struct APIMutationSubmitter: MutationSubmitting {
    private let client: KSeFAPIClient

    public init(client: KSeFAPIClient) {
        self.client = client
    }

    public func submit(_ mutation: PendingMutation) async throws -> MutationSubmitResult {
        do {
            switch mutation.kind {
            case .confirmSuggestion:
                let payload = try JSONDecoder().decode(
                    SuggestionMutationPayload.self, from: mutation.payload
                )
                let amount: Money? = {
                    guard let raw = payload.amount, let currency = payload.currency else {
                        return nil
                    }
                    return Money(
                        rawAmount: raw,
                        currency: CurrencyCode(rawValue: currency)
                    )
                }()
                let result = try await client.confirmSuggestion(
                    id: SuggestionID(rawValue: payload.suggestionID),
                    expectedResourceVersion: payload.expectedResourceVersion,
                    reason: payload.reason,
                    amount: amount,
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                switch result.status {
                case .confirmed, .rejected:
                    return .confirmed
                case .unknown:
                    return .failed(retryable: true, code: "unexpectedReviewStatus")
                }
            case .rejectSuggestion:
                let payload = try JSONDecoder().decode(
                    SuggestionMutationPayload.self, from: mutation.payload
                )
                let result = try await client.rejectSuggestion(
                    id: SuggestionID(rawValue: payload.suggestionID),
                    expectedResourceVersion: payload.expectedResourceVersion,
                    reason: payload.reason,
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                switch result.status {
                case .confirmed, .rejected:
                    return .confirmed
                case .unknown:
                    return .failed(retryable: true, code: "unexpectedReviewStatus")
                }
            case .manualSettlement:
                let payload = try JSONDecoder().decode(
                    ManualSettlementMutationPayload.self, from: mutation.payload
                )
                guard
                    let amount = Money(
                        rawAmount: payload.amount,
                        currency: CurrencyCode(rawValue: payload.currency)
                    )
                else {
                    return .failed(retryable: false, code: "invalidMoney")
                }
                _ = try await client.createManualSettlement(
                    ManualSettlementRequestDTO(
                        invoiceID: payload.invoiceID,
                        amount: amount,
                        method: payload.method,
                        note: payload.note,
                        expectedResourceVersion: payload.expectedResourceVersion,
                        allowOverpayment: payload.allowOverpayment ?? false
                    ),
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                return .confirmed
            case .splitAllocation:
                let payload = try JSONDecoder().decode(
                    SplitAllocationMutationPayload.self, from: mutation.payload
                )
                var lines: [SplitAllocationLineDTO] = []
                lines.reserveCapacity(payload.lines.count)
                for line in payload.lines {
                    guard
                        let amount = Money(
                            rawAmount: line.amount,
                            currency: CurrencyCode(rawValue: payload.currency)
                        )
                    else {
                        return .failed(retryable: false, code: "invalidMoney")
                    }
                    lines.append(
                        SplitAllocationLineDTO(
                            invoiceID: line.invoiceID,
                            amount: amount,
                            expectedResourceVersion: line.expectedResourceVersion,
                            allowOverpayment: line.allowOverpayment ?? false
                        )
                    )
                }
                _ = try await client.createSplitAllocations(
                    SplitAllocationRequestDTO(
                        bankTransactionID: payload.bankTransactionID,
                        expectedBankTransactionResourceVersion:
                            payload.expectedBankTransactionResourceVersion,
                        lines: lines,
                        note: payload.note
                    ),
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                return .confirmed
            case .combineAllocation:
                let payload = try JSONDecoder().decode(
                    CombineAllocationMutationPayload.self, from: mutation.payload
                )
                var sources: [CombineAllocationSourceDTO] = []
                sources.reserveCapacity(payload.sources.count)
                for source in payload.sources {
                    guard
                        let amount = Money(
                            rawAmount: source.amount,
                            currency: CurrencyCode(rawValue: payload.currency)
                        )
                    else {
                        return .failed(retryable: false, code: "invalidMoney")
                    }
                    sources.append(
                        CombineAllocationSourceDTO(
                            bankTransactionID: source.bankTransactionID,
                            amount: amount,
                            expectedResourceVersion: source.expectedResourceVersion
                        )
                    )
                }
                _ = try await client.createCombineAllocations(
                    CombineAllocationRequestDTO(
                        invoiceID: payload.invoiceID,
                        expectedInvoiceResourceVersion: payload.expectedInvoiceResourceVersion,
                        sources: sources,
                        note: payload.note,
                        allowOverpayment: payload.allowOverpayment ?? false
                    ),
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                return .confirmed
            case .classifyBankTransaction:
                let payload = try JSONDecoder().decode(
                    ClassifyBankTransactionMutationPayload.self, from: mutation.payload
                )
                _ = try await client.classifyBankTransaction(
                    id: BankTransactionID(rawValue: payload.bankTransactionID),
                    reason: payload.reason,
                    note: payload.note,
                    expectedResourceVersion: payload.expectedResourceVersion,
                    idempotencyKey: mutation.idempotencyKey,
                    organizationID: mutation.organizationID
                )
                return .confirmed
            case .localNote:
                // Handled by MutationQueue via PendingMutationStore.acceptLocalNote.
                return .failed(retryable: false, code: "localNoteNotNetwork")
            }
        } catch {
            return try MutationSubmissionFailure.result(for: error)
        }
    }
}
