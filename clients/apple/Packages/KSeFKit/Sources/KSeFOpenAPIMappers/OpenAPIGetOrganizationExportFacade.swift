import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/organizations/{organizationID}/exports/{exportID}`
/// (`getOrganizationExport`).
///
/// Org-scoped privacy-export status by id (includes opaque `downloadPath`
/// when completed). Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.organizationExport(organizationID:exportID:)` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.OrganizationExport.asDomain()` (same row
/// mapper as `OpenAPIGetMyLatestExportFacade`). Maps default problem bodies
/// to `APIError.problem` (no explicit `404` in the contract — unknown id /
/// wrong org arrive as default problem).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetOrganizationExportFacade: Sendable {
    package typealias GetOrganizationExportOperation = @Sendable (
        Operations.GetOrganizationExport.Input
    ) async throws -> Operations.GetOrganizationExport.Output

    private let get: GetOrganizationExportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetOrganizationExportOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getOrganizationExport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.organizationExport(organizationID:exportID:)`.
    package func organizationExport(
        organizationID: String,
        exportID: String
    ) async throws -> OrganizationExportDTO {
        let output = try await get(
            .init(path: .init(organizationID: organizationID, exportID: exportID))
        )
        return try output.asOrganizationExportDTO()
    }
}

extension Operations.GetOrganizationExport.Output {
    /// Maps a generated getOrganizationExport output into the hand-written DTO.
    package func asOrganizationExportDTO() throws -> OrganizationExportDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
