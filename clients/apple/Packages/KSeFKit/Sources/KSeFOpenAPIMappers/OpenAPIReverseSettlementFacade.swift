import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the seventh mutating write spike:
/// `POST /v1/settlements/{settlementID}/reverse` (`reverseSettlement`).
///
/// Second settlement-ledger write on the generated path (append-only
/// reverse; sibling of `OpenAPICreateManualSettlementFacade`). Maps path
/// `settlementID` + `Idempotency-Key` + reverse body →
/// `SettlementReverseResultDTO`; explicit `403` / `409` + default problem →
/// `APIError.problem`. Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.reverseSettlement`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SettlementReverseResult.asDomain()`.
///
/// ponytail: ceiling — seventh write-op façade only (settlement reverse;
/// path + reason + expectedResourceVersion + required Idempotency-Key).
/// Eighth write is `OpenAPIClassifyBankTransactionFacade`. revokeSession /
/// other mutating writes + SSE still hand-written. `OpenAPIAuthMiddleware`
/// sketch exists but no live URLSession call parity; inject a stub or a
/// preconfigured `Client` when experimenting. Upgrade: token-provider
/// middleware + more write ops, then decide whether to swap behind
/// `KSeFAPIClient`.
package struct OpenAPIReverseSettlementFacade: Sendable {
    package typealias ReverseSettlementOperation = @Sendable (
        Operations.ReverseSettlement.Input
    ) async throws -> Operations.ReverseSettlement.Output

    private let reverse: ReverseSettlementOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(reverse: @escaping ReverseSettlementOperation) {
        self.reverse = reverse
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.reverseSettlement($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.reverseSettlement(...)`, plus
    /// optional `Idempotency-Key` (required by the OpenAPI contract; generated
    /// when omitted).
    package func reverseSettlement(
        id: String,
        reason: String,
        expectedResourceVersion: String,
        idempotencyKey: UUID? = nil
    ) async throws -> SettlementReverseResultDTO {
        let output = try await reverse(
            .init(
                path: .init(settlementID: id),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(
                    .init(
                        reason: reason,
                        expectedResourceVersion: expectedResourceVersion
                    )
                )
            )
        )
        return try output.asSettlementReverseResultDTO()
    }
}

extension Operations.ReverseSettlement.Output {
    /// Maps a generated reverseSettlement output into the hand-written
    /// result DTO.
    package func asSettlementReverseResultDTO() throws -> SettlementReverseResultDTO {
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
