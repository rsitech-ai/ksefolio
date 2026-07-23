import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the fifteenth mutating write spike:
/// `POST /v1/sync-runs` (`enqueueSyncRun`).
///
/// Sibling of `OpenAPIListSyncRunsFacade` / `OpenAPIGetSyncRunFacade` on the
/// write path (enqueue org-scoped `ksef.sync` + queued sync_run; requires
/// `organization.manage`). Maps required `Idempotency-Key` → `SyncRunDTO`;
/// `202 accepted` + default problem → `APIError.problem`. Construct this type
/// explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport` do
/// **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.enqueueSyncRun` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SyncRun.asDomain()` (same row mapper as list /
/// get). No request body (contract has none). Contract documents success as
/// `202` (not `200`); façade reads `.accepted`.
///
/// ponytail: ceiling — fifteenth write-op façade only (sync enqueue; required
/// Idempotency-Key + `202` accepted / default problem). Sixteenth write is
/// `OpenAPIRevokeSessionFacade`. putClientPolicy / createKsefConnection /
/// revokeKsefConnection / other mutating writes + SSE still hand-written.
/// `OpenAPIAuthMiddleware` sketch exists but no live URLSession call parity;
/// inject a stub or a preconfigured `Client` when experimenting. Upgrade:
/// token-provider middleware + more write ops, then decide whether to swap
/// behind `KSeFAPIClient`.
package struct OpenAPIEnqueueSyncRunFacade: Sendable {
    package typealias EnqueueSyncRunOperation = @Sendable (
        Operations.EnqueueSyncRun.Input
    ) async throws -> Operations.EnqueueSyncRun.Output

    private let enqueue: EnqueueSyncRunOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(enqueue: @escaping EnqueueSyncRunOperation) {
        self.enqueue = enqueue
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.enqueueSyncRun($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.enqueueSyncRun()`.
    /// Optional `idempotencyKey` matches other write façades / private
    /// hand-written `post` (always sends `Idempotency-Key`).
    package func enqueueSyncRun(idempotencyKey: UUID? = nil) async throws -> SyncRunDTO {
        let output = try await enqueue(
            .init(
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                )
            )
        )
        return try output.asEnqueuedSyncRunDTO()
    }
}

extension Operations.EnqueueSyncRun.Output {
    /// Maps a generated enqueueSyncRun output into the hand-written DTO.
    package func asEnqueuedSyncRunDTO() throws -> SyncRunDTO {
        switch self {
        case let .accepted(accepted):
            return try accepted.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
