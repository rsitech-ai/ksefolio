import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/sync-runs`.
///
/// Closest OpenAPI list op after `listDevices` (no such op — only
/// `registerDevice` / `updateDevice`). Construct this type explicitly (or wrap
/// a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.listSyncRuns` remains the
/// shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SyncRunPage.asDomain()` (and per-row
/// `SyncRun.asDomain()`).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListSyncRunsFacade: Sendable {
    package typealias ListSyncRunsOperation = @Sendable (
        Operations.ListSyncRuns.Input
    ) async throws -> Operations.ListSyncRuns.Output

    private let list: ListSyncRunsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListSyncRunsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listSyncRuns($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listSyncRuns`.
    package func listSyncRuns(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> SyncRunPageDTO {
        let output = try await list(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asSyncRunPageDTO()
    }
}

extension Operations.ListSyncRuns.Output {
    /// Maps a generated listSyncRuns output into the hand-written page DTO.
    package func asSyncRunPageDTO() throws -> SyncRunPageDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
