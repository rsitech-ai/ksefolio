import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the eighteenth mutating write spike:
/// `POST /v1/settlements/allocations/combine` (`createCombineAllocations`).
///
/// Preferred sibling of `OpenAPICreateSplitAllocationsFacade` — many-to-one
/// bank payment allocation (design §18.2 conservation). Maps hand-written
/// `CombineAllocationRequestDTO` + `Idempotency-Key` →
/// `CombineAllocationResultDTO`; explicit `403` / `409` + default problem →
/// `APIError.problem`. Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.createCombineAllocations`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.CombineAllocationResult.asDomain()` (and per-
/// source `CombineAllocationSourceResult.asDomain()`).
///
/// ponytail: ceiling — eighteenth write-op façade only (combine allocations;
/// request sources + Idempotency-Key + `200` / explicit `403` / `409` /
/// default problem). Nineteenth write is
/// `OpenAPIRequeueDeadLetterJobFacade`. putClientPolicy /
/// createKsefConnection / revokeKsefConnection / credential/auth manage +
/// SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPICreateCombineAllocationsFacade: Sendable {
    package typealias CreateCombineAllocationsOperation = @Sendable (
        Operations.CreateCombineAllocations.Input
    ) async throws -> Operations.CreateCombineAllocations.Output

    private let create: CreateCombineAllocationsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateCombineAllocationsOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createCombineAllocations($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createCombineAllocations(_:)`.
    package func createCombineAllocations(
        _ body: CombineAllocationRequestDTO,
        idempotencyKey: UUID? = nil
    ) async throws -> CombineAllocationResultDTO {
        let output = try await create(
            .init(
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(Self.generatedRequest(from: body))
            )
        )
        return try output.asCombineAllocationResultDTO()
    }

    private static func generatedRequest(
        from body: CombineAllocationRequestDTO
    ) -> Components.Schemas.CombineAllocationRequest {
        .init(
            invoiceID: body.invoiceID,
            expectedInvoiceResourceVersion: body.expectedInvoiceResourceVersion,
            note: body.note,
            allowOverpayment: body.allowOverpayment,
            sources: body.sources.map { source in
                .init(
                    bankTransactionID: source.bankTransactionID,
                    amount: .init(
                        amount: source.amount.rawAmount,
                        currency: source.amount.currency.rawValue
                    ),
                    expectedResourceVersion: source.expectedResourceVersion
                )
            }
        )
    }
}

extension Operations.CreateCombineAllocations.Output {
    /// Maps a generated createCombineAllocations output into the hand-written
    /// result DTO.
    package func asCombineAllocationResultDTO() throws -> CombineAllocationResultDTO {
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
