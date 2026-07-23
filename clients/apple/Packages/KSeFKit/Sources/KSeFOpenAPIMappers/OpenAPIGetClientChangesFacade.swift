import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/client/changes` (`getClientChanges`).
///
/// Cursor change-feed page (sync engine input). Construct this type explicitly
/// (or wrap a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.changesPage(after:limit:)`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ChangePage.asDomain()` (and per-row
/// `Change.asDomain()`). Maps default problem bodies to `APIError.problem`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetClientChangesFacade: Sendable {
    package typealias GetClientChangesOperation = @Sendable (
        Operations.GetClientChanges.Input
    ) async throws -> Operations.GetClientChanges.Output

    private let get: GetClientChangesOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetClientChangesOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getClientChanges($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.changesPage(after:limit:)`.
    package func changesPage(
        after cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> ChangePageDTO {
        let output = try await get(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asChangePageDTO()
    }
}

extension Operations.GetClientChanges.Output {
    /// Maps a generated getClientChanges output into the hand-written DTO.
    package func asChangePageDTO() throws -> ChangePageDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
