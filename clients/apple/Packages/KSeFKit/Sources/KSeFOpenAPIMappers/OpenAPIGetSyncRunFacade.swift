import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/sync-runs/{syncRunID}` (`getSyncRun`).
///
/// Org-scoped sync-run detail by id (same shape as list items). Used when a
/// run is known by id (enqueue result, deep link) but is missing from the
/// local cache / first list page. Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.syncRun(id:)` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SyncRun.asDomain()` (same row mapper as
/// `OpenAPIListSyncRunsFacade`). Maps default problem bodies to
/// `APIError.problem` (no explicit `404` in the contract — unknown id /
/// wrong org arrive as default problem).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetSyncRunFacade: Sendable {
    package typealias GetSyncRunOperation = @Sendable (
        Operations.GetSyncRun.Input
    ) async throws -> Operations.GetSyncRun.Output

    private let get: GetSyncRunOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetSyncRunOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getSyncRun($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.syncRun(id:)`.
    package func syncRun(id: String) async throws -> SyncRunDTO {
        let output = try await get(
            .init(path: .init(syncRunID: id))
        )
        return try output.asSyncRunDTO()
    }
}

extension Operations.GetSyncRun.Output {
    /// Maps a generated getSyncRun output into the hand-written DTO.
    package func asSyncRunDTO() throws -> SyncRunDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
