import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one report-only call:
/// `POST /v1/ops/object-store/reconcile` (`reconcileObjectStore`).
///
/// No `getReconciliationSuggestion` (or other get-by-id) exists in the
/// contract; financial recon/settlement GETs (`listReconciliationInbox`,
/// aging/cash-flow, bank tx, dashboard) are already façaded. This is the
/// next remaining report-only “reconcile” op (never deletes store objects).
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.reconcileObjectStore()` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ObjectStoreReconcileReport.asDomain()`. Maps
/// explicit `403` (`organization.manage` missing) and default problem bodies
/// to `APIError.problem`.
///
/// ponytail: ceiling — HTTP POST despite report-only semantics; spike was
/// GET-first. `OpenAPIAuthMiddleware` sketch exists but no live URLSession
/// call parity; inject a stub or a preconfigured `Client` when experimenting.
/// Upgrade: token-provider middleware + more operations, then decide whether
/// to swap behind `KSeFAPIClient`.
package struct OpenAPIReconcileObjectStoreFacade: Sendable {
    package typealias ReconcileObjectStoreOperation = @Sendable (
        Operations.ReconcileObjectStore.Input
    ) async throws -> Operations.ReconcileObjectStore.Output

    private let reconcile: ReconcileObjectStoreOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(reconcile: @escaping ReconcileObjectStoreOperation) {
        self.reconcile = reconcile
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.reconcileObjectStore($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.reconcileObjectStore()`.
    package func reconcileObjectStore() async throws -> ObjectStoreReconcileReportDTO {
        let output = try await reconcile(.init())
        return try output.asObjectStoreReconcileReportDTO()
    }
}

extension Operations.ReconcileObjectStore.Output {
    /// Maps a generated reconcileObjectStore output into the hand-written DTO.
    package func asObjectStoreReconcileReportDTO() throws -> ObjectStoreReconcileReportDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
