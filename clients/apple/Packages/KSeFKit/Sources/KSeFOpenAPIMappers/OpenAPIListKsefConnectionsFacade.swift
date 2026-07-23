import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/ksef-connections` (`listKsefConnections`).
///
/// Closest OpenAPI list op for KSeF connection credentials.
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.listKsefConnections` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.KsefConnectionList.asDomain()` (and per-row
/// `KsefConnection.asDomain()`).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListKsefConnectionsFacade: Sendable {
    package typealias ListKsefConnectionsOperation = @Sendable (
        Operations.ListKsefConnections.Input
    ) async throws -> Operations.ListKsefConnections.Output

    private let list: ListKsefConnectionsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListKsefConnectionsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listKsefConnections($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listKsefConnections`.
    package func listKsefConnections() async throws -> KsefConnectionListDTO {
        let output = try await list(.init())
        return try output.asKsefConnectionListDTO()
    }
}

extension Operations.ListKsefConnections.Output {
    /// Maps a generated listKsefConnections output into the hand-written list DTO.
    package func asKsefConnectionListDTO() throws -> KsefConnectionListDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
