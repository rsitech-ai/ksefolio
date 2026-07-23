import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/audit-events`.
///
/// Ops-facing audit trail (`audit.read`). Construct this type explicitly (or
/// wrap a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.listAuditEvents` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.AuditEventPage.asDomain()` (and per-row
/// `AuditEvent.asDomain()`). Maps explicit `403` (`audit.read` missing) and
/// default problem bodies to `APIError.problem`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListAuditEventsFacade: Sendable {
    package typealias ListAuditEventsOperation = @Sendable (
        Operations.ListAuditEvents.Input
    ) async throws -> Operations.ListAuditEvents.Output

    private let list: ListAuditEventsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListAuditEventsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listAuditEvents($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listAuditEvents`.
    package func listAuditEvents(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> AuditEventPageDTO {
        let output = try await list(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asAuditEventPageDTO()
    }
}

extension Operations.ListAuditEvents.Output {
    /// Maps a generated listAuditEvents output into the hand-written page DTO.
    package func asAuditEventPageDTO() throws -> AuditEventPageDTO {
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
