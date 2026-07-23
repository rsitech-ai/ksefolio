import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the sixteenth mutating write spike:
/// `DELETE /v1/sessions/{sessionID}` (`revokeSession`).
///
/// Sibling of `OpenAPIListSessionsFacade` / `OpenAPIRevokeDeviceFacade` on the
/// write path (remote revoke of a device session and its refresh family).
/// Maps path `sessionID` + `204` → void; default problem → `APIError.problem`.
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPI` remains the shipping default (no silent swap).
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Contract documents success as `204` (not `200`); façade reads `.noContent`.
/// No request body / idempotency header (contract has none).
///
/// ponytail: ceiling — sixteenth write-op façade only (session revoke; path +
/// `204` noContent / default problem). Seventeenth write is
/// `OpenAPICreateSplitAllocationsFacade`. putClientPolicy /
/// createKsefConnection / revokeKsefConnection / other mutating writes + SSE
/// still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIRevokeSessionFacade: Sendable {
    package typealias RevokeSessionOperation = @Sendable (
        Operations.RevokeSession.Input
    ) async throws -> Operations.RevokeSession.Output

    private let revoke: RevokeSessionOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(revoke: @escaping RevokeSessionOperation) {
        self.revoke = revoke
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.revokeSession($0) }
    }

    /// Call-site shape for `DELETE /v1/sessions/{sessionID}` (`revokeSession`).
    package func revokeSession(id: String) async throws {
        let output = try await revoke(
            .init(path: .init(sessionID: id))
        )
        try output.asRevokedSession()
    }
}

extension Operations.RevokeSession.Output {
    /// Maps a generated revokeSession output into success (void) or `APIError`.
    package func asRevokedSession() throws {
        switch self {
        case .noContent:
            return
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
