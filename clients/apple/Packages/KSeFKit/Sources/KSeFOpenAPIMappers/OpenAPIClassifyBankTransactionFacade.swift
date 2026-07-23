import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the eighth mutating write spike:
/// `POST /v1/bank-transactions/{bankTransactionID}/classify`
/// (`classifyBankTransaction`).
///
/// Closest remaining mutating write after settlement reverse (bank-tx
/// classify without settlement; zeros availableAmount). Maps path
/// `bankTransactionID` + `Idempotency-Key` + classify body →
/// `ClassifyBankTransactionResultDTO`; explicit `403` / `409` + default
/// problem → `APIError.problem`. Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.classifyBankTransaction`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ClassifyBankTransactionResult.asDomain()`.
/// Closed request `reason` rejects unknown wire values via
/// `OpenAPIMappingError.unsupportedClassifyBankTransactionReason`.
/// Contract documents `403` / `409` as `application/json` (not
/// `application/problem+json`); façade reads `.json` for those cases.
///
/// ponytail: ceiling — eighth write-op façade only (bank-tx classify;
/// path + closed reason + optional note + expectedResourceVersion +
/// required Idempotency-Key). Ninth write is
/// `OpenAPICreateBankImportFacade`. revokeSession / other mutating writes +
/// SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIClassifyBankTransactionFacade: Sendable {
    package typealias ClassifyBankTransactionOperation = @Sendable (
        Operations.ClassifyBankTransaction.Input
    ) async throws -> Operations.ClassifyBankTransaction.Output

    private let classify: ClassifyBankTransactionOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(classify: @escaping ClassifyBankTransactionOperation) {
        self.classify = classify
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.classifyBankTransaction($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.classifyBankTransaction(...)`.
    package func classifyBankTransaction(
        id: BankTransactionID,
        reason: String,
        note: String? = nil,
        expectedResourceVersion: String,
        idempotencyKey: UUID? = nil
    ) async throws -> ClassifyBankTransactionResultDTO {
        guard let reasonPayload = Components.Schemas.ClassifyBankTransactionRequest.ReasonPayload(
            rawValue: reason
        ) else {
            throw OpenAPIMappingError.unsupportedClassifyBankTransactionReason(reason)
        }
        let output = try await classify(
            .init(
                path: .init(bankTransactionID: id.rawValue),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(
                    .init(
                        reason: reasonPayload,
                        note: note,
                        expectedResourceVersion: expectedResourceVersion
                    )
                )
            )
        )
        return try output.asClassifyBankTransactionResultDTO()
    }
}

extension Operations.ClassifyBankTransaction.Output {
    /// Maps a generated classifyBankTransaction output into the hand-written
    /// result DTO.
    package func asClassifyBankTransactionResultDTO() throws -> ClassifyBankTransactionResultDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .forbidden(forbidden):
            // Contract: 403 body is application/json (not problem+json).
            throw APIError.problem(try forbidden.body.json.asDomain())
        case let .conflict(conflict):
            // Contract: 409 body is application/json (not problem+json).
            throw APIError.problem(try conflict.body.json.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
