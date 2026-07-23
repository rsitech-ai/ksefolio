import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the seventeenth mutating write spike:
/// `POST /v1/settlements/allocations` (`createSplitAllocations`).
///
/// Financial recon / settlement-ledger write on the generated path (one-to-many
/// bank payment allocation; design §18.2 conservation). Closest remaining
/// settlement write after revokeSession on the write-path spike. Maps
/// hand-written `SplitAllocationRequestDTO` + `Idempotency-Key` →
/// `SplitAllocationResultDTO`; explicit `403` / `409` + default problem →
/// `APIError.problem`. Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.createSplitAllocations`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SplitAllocationResult.asDomain()` (and per-line
/// `SplitAllocationLineResult.asDomain()`).
///
/// ponytail: ceiling — seventeenth write-op façade only (split allocations;
/// request lines + Idempotency-Key + `200` / explicit `403` / `409` /
/// default problem). Eighteenth write is
/// `OpenAPICreateCombineAllocationsFacade`. Nineteenth write is
/// `OpenAPIRequeueDeadLetterJobFacade`. putClientPolicy /
/// createKsefConnection / revokeKsefConnection / credential/auth manage +
/// SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPICreateSplitAllocationsFacade: Sendable {
    package typealias CreateSplitAllocationsOperation = @Sendable (
        Operations.CreateSplitAllocations.Input
    ) async throws -> Operations.CreateSplitAllocations.Output

    private let create: CreateSplitAllocationsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateSplitAllocationsOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createSplitAllocations($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createSplitAllocations(_:)`.
    package func createSplitAllocations(
        _ body: SplitAllocationRequestDTO,
        idempotencyKey: UUID? = nil
    ) async throws -> SplitAllocationResultDTO {
        let output = try await create(
            .init(
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(Self.generatedRequest(from: body))
            )
        )
        return try output.asSplitAllocationResultDTO()
    }

    private static func generatedRequest(
        from body: SplitAllocationRequestDTO
    ) -> Components.Schemas.SplitAllocationRequest {
        .init(
            bankTransactionID: body.bankTransactionID,
            expectedBankTransactionResourceVersion:
                body.expectedBankTransactionResourceVersion,
            note: body.note,
            lines: body.lines.map { line in
                .init(
                    invoiceID: line.invoiceID,
                    amount: .init(
                        amount: line.amount.rawAmount,
                        currency: line.amount.currency.rawValue
                    ),
                    expectedResourceVersion: line.expectedResourceVersion,
                    allowOverpayment: line.allowOverpayment
                )
            }
        )
    }
}

extension Operations.CreateSplitAllocations.Output {
    /// Maps a generated createSplitAllocations output into the hand-written
    /// result DTO.
    package func asSplitAllocationResultDTO() throws -> SplitAllocationResultDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .conflict(conflict):
            throw APIError.problem(try conflict.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
