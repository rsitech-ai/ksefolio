import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/client-policy`.
///
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.clientPolicy()` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ClientPolicy.asDomain()`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetClientPolicyFacade: Sendable {
    package typealias GetClientPolicyOperation = @Sendable (
        Operations.GetClientPolicy.Input
    ) async throws -> Operations.GetClientPolicy.Output

    private let get: GetClientPolicyOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetClientPolicyOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getClientPolicy($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.clientPolicy()`.
    package func clientPolicy() async throws -> ClientPolicyDTO {
        let output = try await get(.init())
        return try output.asClientPolicyDTO()
    }
}

extension Operations.GetClientPolicy.Output {
    /// Maps a generated getClientPolicy output into the hand-written DTO.
    package func asClientPolicyDTO() throws -> ClientPolicyDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
