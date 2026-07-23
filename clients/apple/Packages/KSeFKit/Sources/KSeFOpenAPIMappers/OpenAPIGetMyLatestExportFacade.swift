import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/me/export` (`getMyLatestExport`).
///
/// Latest privacy export for the authenticated user in the active organization.
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.myLatestExport()` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.OrganizationExport.asDomain()`. Maps explicit
/// `404` (no export yet) and default problem bodies to `APIError.problem`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetMyLatestExportFacade: Sendable {
    package typealias GetMyLatestExportOperation = @Sendable (
        Operations.GetMyLatestExport.Input
    ) async throws -> Operations.GetMyLatestExport.Output

    private let get: GetMyLatestExportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetMyLatestExportOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getMyLatestExport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.myLatestExport()`.
    package func myLatestExport() async throws -> OrganizationExportDTO {
        let output = try await get(.init())
        return try output.asOrganizationExportDTO()
    }
}

extension Operations.GetMyLatestExport.Output {
    /// Maps a generated getMyLatestExport output into the hand-written DTO.
    package func asOrganizationExportDTO() throws -> OrganizationExportDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .notFound(notFound):
            throw APIError.problem(try notFound.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
