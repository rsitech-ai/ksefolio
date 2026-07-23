import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the third mutating write spike:
/// `DELETE /v1/devices/{deviceID}` (`revokeDevice` — delete device).
///
/// Closest remaining delete/revoke write after `registerDevice` /
/// `updateDevice` (same device resource; `revokeSession` is the sibling
/// session-path delete). Maps path `deviceID` + `204` → void; default
/// problem → `APIError.problem`. Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPI` remains the shipping default
/// (no silent swap).
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// ponytail: ceiling — third write-op façade only (void delete); follow-ons
/// are `OpenAPIRejectSuggestionFacade` / `OpenAPIConfirmSuggestionFacade` /
/// `OpenAPICreateManualSettlementFacade`. revokeSession / other mutating
/// writes + SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but
/// no live URLSession call parity; inject a stub or a preconfigured `Client`
/// when experimenting. Upgrade: token-provider middleware + more write ops,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIRevokeDeviceFacade: Sendable {
    package typealias RevokeDeviceOperation = @Sendable (
        Operations.RevokeDevice.Input
    ) async throws -> Operations.RevokeDevice.Output

    private let revoke: RevokeDeviceOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(revoke: @escaping RevokeDeviceOperation) {
        self.revoke = revoke
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.revokeDevice($0) }
    }

    /// Call-site shape for `DELETE /v1/devices/{deviceID}` (`revokeDevice`).
    package func revokeDevice(id: String) async throws {
        let output = try await revoke(
            .init(path: .init(deviceID: id))
        )
        try output.asRevoked()
    }
}

extension Operations.RevokeDevice.Output {
    /// Maps a generated revokeDevice output into success (void) or `APIError`.
    package func asRevoked() throws {
        switch self {
        case .noContent:
            return
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
