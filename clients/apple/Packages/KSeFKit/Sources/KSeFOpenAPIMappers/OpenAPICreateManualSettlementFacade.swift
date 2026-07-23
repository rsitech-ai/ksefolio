import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the sixth mutating write spike:
/// `POST /v1/settlements/manual` (`createManualSettlement`).
///
/// First settlement-ledger write on the generated path (manual create;
/// sibling of recon Review confirm/reject). Maps hand-written
/// `ManualSettlementRequestDTO` + `Idempotency-Key` →
/// `ManualSettlementResultDTO`; explicit `403` / `409` + default problem →
/// `APIError.problem`. Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.createManualSettlement`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ManualSettlementResult.asDomain()`. Closed
/// request `method` rejects unknown wire values via
/// `OpenAPIMappingError.unsupportedManualSettlementMethod`.
///
/// ponytail: ceiling — sixth write-op façade (manual settlement create;
/// closed method enum + required excessAmount mapped into optional DTO).
/// Seventh write is `OpenAPIReverseSettlementFacade`; eighth is
/// `OpenAPIClassifyBankTransactionFacade`. revokeSession / other mutating
/// writes + SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists
/// but no live URLSession call parity; inject a stub or a preconfigured
/// `Client` when experimenting. Upgrade: token-provider middleware + more
/// write ops, then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPICreateManualSettlementFacade: Sendable {
    package typealias CreateManualSettlementOperation = @Sendable (
        Operations.CreateManualSettlement.Input
    ) async throws -> Operations.CreateManualSettlement.Output

    private let create: CreateManualSettlementOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateManualSettlementOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createManualSettlement($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createManualSettlement(_:)`.
    package func createManualSettlement(
        _ body: ManualSettlementRequestDTO,
        idempotencyKey: UUID? = nil
    ) async throws -> ManualSettlementResultDTO {
        let output = try await create(
            .init(
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(try Self.generatedRequest(from: body))
            )
        )
        return try output.asManualSettlementResultDTO()
    }

    private static func generatedRequest(
        from body: ManualSettlementRequestDTO
    ) throws -> Components.Schemas.ManualSettlementRequest {
        guard let method = Components.Schemas.ManualSettlementRequest.MethodPayload(
            rawValue: body.method
        ) else {
            throw OpenAPIMappingError.unsupportedManualSettlementMethod(body.method)
        }
        return .init(
            invoiceID: body.invoiceID,
            amount: .init(
                amount: body.amount.rawAmount,
                currency: body.amount.currency.rawValue
            ),
            method: method,
            note: body.note,
            expectedResourceVersion: body.expectedResourceVersion,
            allowOverpayment: body.allowOverpayment
        )
    }
}

extension Operations.CreateManualSettlement.Output {
    /// Maps a generated createManualSettlement output into the hand-written
    /// result DTO.
    package func asManualSettlementResultDTO() throws -> ManualSettlementResultDTO {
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
