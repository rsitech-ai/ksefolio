import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/notification-events/{eventID}` (`getNotificationEvent`).
///
/// Authorized notification detail after an opaque push or deep link.
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.notificationEvent(id:)` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.NotificationEvent.asDomain()`. Maps explicit
/// `404` (unknown event / wrong org) and default problem bodies to
/// `APIError.problem`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetNotificationEventFacade: Sendable {
    package typealias GetNotificationEventOperation = @Sendable (
        Operations.GetNotificationEvent.Input
    ) async throws -> Operations.GetNotificationEvent.Output

    private let get: GetNotificationEventOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetNotificationEventOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getNotificationEvent($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.notificationEvent(id:)`.
    package func notificationEvent(id: String) async throws -> NotificationEventDTO {
        let output = try await get(
            .init(path: .init(eventID: id))
        )
        return try output.asNotificationEventDTO()
    }
}

extension Operations.GetNotificationEvent.Output {
    /// Maps a generated getNotificationEvent output into the hand-written DTO.
    package func asNotificationEventDTO() throws -> NotificationEventDTO {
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
