import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the thirteenth mutating write spike:
/// `POST /v1/me/deletion-request` (`createDeletionRequest`).
///
/// Sibling of `OpenAPICreateOrganizationExportFacade` on the privacy
/// write path (account deletion / wipe request; sessions cleared, org
/// financial records stay under legal hold). Maps hand-written
/// `DeletionRequestCreateDTO` → `DeletionRequestDTO`; `202 accepted` +
/// default problem → `APIError.problem`. Construct this type explicitly
/// (or wrap a generated `Client`). Apps and `KSeFAppSupport` do **not**
/// link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.createDeletionRequest` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.DeletionRequest.asDomain()`. Request body is
/// a single open `Bool` (no closed enum reject). Contract documents success
/// as `202` (not `200`); façade reads `.accepted`. Generated input has no
/// `Idempotency-Key` header (unlike other write façades / hand-written
/// `post`); call-site matches `KSeFAPIClient.createDeletionRequest(_:)`.
///
/// ponytail: ceiling — thirteenth write-op façade only (account deletion
/// request; body + `202` accepted / default problem). Fourteenth write is
/// `OpenAPIUpdateOrganizationMemberRoleFacade`. revokeSession /
/// putClientPolicy / other mutating writes + SSE still hand-written.
/// `OpenAPIAuthMiddleware` sketch exists but no live URLSession call parity;
/// inject a stub or a preconfigured `Client` when experimenting. Upgrade:
/// token-provider middleware + more write ops, then decide whether to swap
/// behind `KSeFAPIClient`.
package struct OpenAPICreateDeletionRequestFacade: Sendable {
    package typealias CreateDeletionRequestOperation = @Sendable (
        Operations.CreateDeletionRequest.Input
    ) async throws -> Operations.CreateDeletionRequest.Output

    private let create: CreateDeletionRequestOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateDeletionRequestOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createDeletionRequest($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createDeletionRequest(_:)`.
    package func createDeletionRequest(
        _ body: DeletionRequestCreateDTO = .init()
    ) async throws -> DeletionRequestDTO {
        let output = try await create(
            .init(
                body: .json(
                    .init(acknowledgeLegalHold: body.acknowledgeLegalHold)
                )
            )
        )
        return try output.asDeletionRequestDTO()
    }
}

extension Operations.CreateDeletionRequest.Output {
    /// Maps a generated createDeletionRequest output into the hand-written DTO.
    package func asDeletionRequestDTO() throws -> DeletionRequestDTO {
        switch self {
        case let .accepted(accepted):
            return try accepted.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
