import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/reconciliation/inbox`.
///
/// Closest OpenAPI operation to a “list reconciliation suggestions” call
/// (`listReconciliationInbox`). Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.reconciliationInbox`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ReconciliationInboxPage.asDomain()` (and per-row
/// `ReconciliationSuggestion.asDomain()`).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListReconciliationInboxFacade: Sendable {
    package typealias ListReconciliationInboxOperation = @Sendable (
        Operations.ListReconciliationInbox.Input
    ) async throws -> Operations.ListReconciliationInbox.Output

    private let list: ListReconciliationInboxOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListReconciliationInboxOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listReconciliationInbox($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.reconciliationInbox`.
    package func reconciliationInbox(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> ReconciliationInboxPageDTO {
        let output = try await list(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asReconciliationInboxPageDTO()
    }
}

extension Operations.ListReconciliationInbox.Output {
    /// Maps a generated listReconciliationInbox output into the hand-written page DTO.
    package func asReconciliationInboxPageDTO() throws -> ReconciliationInboxPageDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
