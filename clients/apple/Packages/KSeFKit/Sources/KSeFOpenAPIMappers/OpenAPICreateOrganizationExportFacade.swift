import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the twelfth mutating write spike:
/// `POST /v1/organizations/{organizationID}/exports` (`createOrganizationExport`).
///
/// Sibling of `OpenAPIGetOrganizationExportFacade` /
/// `OpenAPIGetMyLatestExportFacade` on the write path (enqueue privacy
/// export). Maps path `organizationID` + hand-written
/// `OrganizationExportRequestDTO` + `Idempotency-Key` →
/// `OrganizationExportDTO`; `202 accepted` / explicit `403` + default
/// problem → `APIError.problem`. Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.createOrganizationExport` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.OrganizationExport.asDomain()`. Closed request
/// `format` enum rejects unknown wire values via
/// `OpenAPIMappingError.unsupportedOrganizationExportFormat`. Contract
/// documents success as `202` (not `200`); façade reads `.accepted`.
///
/// ponytail: ceiling — twelfth write-op façade only (org privacy export
/// enqueue; path + body + closed format + required Idempotency-Key + `202`
/// accepted / explicit `403`). Thirteenth write is
/// `OpenAPICreateDeletionRequestFacade`. revokeSession /
/// updateOrganizationMemberRole / other mutating writes + SSE still
/// hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPICreateOrganizationExportFacade: Sendable {
    package typealias CreateOrganizationExportOperation = @Sendable (
        Operations.CreateOrganizationExport.Input
    ) async throws -> Operations.CreateOrganizationExport.Output

    private let create: CreateOrganizationExportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(create: @escaping CreateOrganizationExportOperation) {
        self.create = create
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.createOrganizationExport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.createOrganizationExport`.
    /// Optional `idempotencyKey` matches other write façades / private
    /// hand-written `post` (always sends `Idempotency-Key`).
    package func createOrganizationExport(
        organizationID: String,
        request: OrganizationExportRequestDTO = .init(),
        idempotencyKey: UUID? = nil
    ) async throws -> OrganizationExportDTO {
        let output = try await create(
            .init(
                path: .init(organizationID: organizationID),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(try Self.generatedRequest(from: request))
            )
        )
        return try output.asOrganizationExportDTO()
    }

    private static func generatedRequest(
        from request: OrganizationExportRequestDTO
    ) throws -> Components.Schemas.OrganizationExportRequest {
        guard let format = Components.Schemas.OrganizationExportRequest.FormatPayload(
            rawValue: request.format
        ) else {
            throw OpenAPIMappingError.unsupportedOrganizationExportFormat(request.format)
        }
        return .init(
            format: format,
            includeRaw: request.includeRaw
        )
    }
}

extension Operations.CreateOrganizationExport.Output {
    /// Maps a generated createOrganizationExport output into the hand-written DTO.
    package func asOrganizationExportDTO() throws -> OrganizationExportDTO {
        switch self {
        case let .accepted(accepted):
            return try accepted.body.json.asDomain()
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
