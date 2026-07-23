import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the ninth mutating write spike:
/// `POST /v1/bank-imports` (`createBankImport`).
///
/// Closest remaining financial-recon write after bank-tx classify (statement
/// upload into quarantine; app call-site `importBankStatement`). Maps
/// hand-written `BankImportCreateDTO` + `Idempotency-Key` → `BankImportDTO`;
/// `202 accepted` + default problem → `APIError.problem`. Construct this type
/// explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport` do
/// **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.createBankImport` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.BankImport.asDomain()`. Request body fields are
/// open strings (no closed enum reject). Contract documents success as `202`
/// (not `200`); façade reads `.accepted`.
///
/// ponytail: ceiling — ninth write-op façade only (bank statement import;
/// body + required Idempotency-Key + `202` accepted). Tenth write is
/// `OpenAPIReverseBankImportFacade`. revokeSession / other mutating writes +
/// SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPICreateBankImportFacade: Sendable {
    package typealias CreateBankImportOperation = @Sendable (
        Operations.CreateBankImport.Input
    ) async throws -> Operations.CreateBankImport.Output

    private let create: CreateBankImportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateBankImportOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createBankImport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createBankImport(_:)`.
    /// Optional `idempotencyKey` matches other write façades / private
    /// hand-written `post` (always sends `Idempotency-Key`).
    package func createBankImport(
        _ body: BankImportCreateDTO,
        idempotencyKey: UUID? = nil
    ) async throws -> BankImportDTO {
        let output = try await create(
            .init(
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(
                    .init(
                        formatHint: body.formatHint,
                        contentBase64: body.contentBase64,
                        profileId: body.profileId,
                        csvProfileJson: body.csvProfileJson
                    )
                )
            )
        )
        return try output.asBankImportDTO()
    }
}

extension Operations.CreateBankImport.Output {
    /// Maps a generated createBankImport output into the hand-written DTO.
    package func asBankImportDTO() throws -> BankImportDTO {
        switch self {
        case let .accepted(accepted):
            return try accepted.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
