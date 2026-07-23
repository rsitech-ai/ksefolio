import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/sessions` (`listSessions`).
///
/// Closest OpenAPI list op for device sessions (no separate `listDevices`
/// list — register/update only). Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.listSessions` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.SessionList.asDomain()` (and per-row
/// `DeviceSession.asDomain()`).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListSessionsFacade: Sendable {
    package typealias ListSessionsOperation = @Sendable (
        Operations.ListSessions.Input
    ) async throws -> Operations.ListSessions.Output

    private let list: ListSessionsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListSessionsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listSessions($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listSessions`.
    package func listSessions() async throws -> SessionListDTO {
        let output = try await list(.init())
        return try output.asSessionListDTO()
    }
}

extension Operations.ListSessions.Output {
    /// Maps a generated listSessions output into the hand-written list DTO.
    package func asSessionListDTO() throws -> SessionListDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
