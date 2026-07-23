import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/client/bootstrap` (`getClientBootstrap`).
///
/// Session-entry payload: orgs, capabilities, policy, server compatibility, and
/// optional first-page invoices. Closest OpenAPI op for organization membership
/// at sign-in (`listOrganizations` is not in the contract). Construct this type
/// explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport` do
/// **not** link `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.bootstrap`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.Bootstrap.asDomain()` (and nested
/// Organization / ClientPolicy / ServerCompatibility / InvoiceSummary mappers).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetClientBootstrapFacade: Sendable {
    package typealias GetClientBootstrapOperation = @Sendable (
        Operations.GetClientBootstrap.Input
    ) async throws -> Operations.GetClientBootstrap.Output

    private let get: GetClientBootstrapOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetClientBootstrapOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getClientBootstrap($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.bootstrap`.
    package func bootstrap() async throws -> BootstrapDTO {
        let output = try await get(.init())
        return try output.asBootstrapDTO()
    }
}

extension Operations.GetClientBootstrap.Output {
    /// Maps a generated getClientBootstrap output into the hand-written DTO.
    package func asBootstrapDTO() throws -> BootstrapDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
