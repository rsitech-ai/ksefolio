import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the tenth mutating write spike:
/// `POST /v1/bank-imports/{importID}/reverse` (`reverseBankImport`).
///
/// Sibling of `OpenAPICreateBankImportFacade` (append-only reverse of a
/// committed bank import; restores invoice open amounts, clears available
/// transaction value, cancels pending suggestions). Maps path `importID` +
/// `Idempotency-Key` + optional reverse reason → `BankImportDTO`; explicit
/// `409` (`application/json`) + default problem → `APIError.problem`.
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.reverseBankImport` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.BankImport.asDomain()`. Optional `reason` is an
/// open string (no closed enum reject). Contract documents `409` as
/// `application/json` (not `application/problem+json`); façade reads `.json`
/// for that case.
///
/// ponytail: ceiling — tenth write-op façade only (bank-import reverse; path
/// + optional reason + required Idempotency-Key + `200` ok / explicit `409`).
/// Eleventh write is `OpenAPIUpdateClientPolicyFacade`. revokeSession /
/// other mutating writes + SSE still hand-written. `OpenAPIAuthMiddleware`
/// sketch exists but no live URLSession call parity; inject a stub or a
/// preconfigured `Client` when experimenting. Upgrade: token-provider
/// middleware + more write ops, then decide whether to swap behind
/// `KSeFAPIClient`.
package struct OpenAPIReverseBankImportFacade: Sendable {
    package typealias ReverseBankImportOperation = @Sendable (
        Operations.ReverseBankImport.Input
    ) async throws -> Operations.ReverseBankImport.Output

    private let reverse: ReverseBankImportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(reverse: @escaping ReverseBankImportOperation) {
        self.reverse = reverse
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.reverseBankImport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.reverseBankImport(...)`, plus
    /// optional `Idempotency-Key` (required by the OpenAPI contract; generated
    /// when omitted).
    package func reverseBankImport(
        id: String,
        reason: String? = nil,
        idempotencyKey: UUID? = nil
    ) async throws -> BankImportDTO {
        let output = try await reverse(
            .init(
                path: .init(importID: id),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(.init(reason: reason))
            )
        )
        return try output.asBankImportDTO()
    }
}

extension Operations.ReverseBankImport.Output {
    /// Maps a generated reverseBankImport output into the hand-written DTO.
    package func asBankImportDTO() throws -> BankImportDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .conflict(conflict):
            // Contract: 409 body is application/json (not problem+json).
            throw APIError.problem(try conflict.body.json.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
