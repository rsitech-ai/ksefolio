import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Generated-client façade for one read-only call:
/// `GET /v1/dashboard` (`getDashboard`).
///
/// Authoritative Overview payload (totals, sync freshness, certificate alerts).
/// `KSeFAppSupport` composes this behind its app-owned `DashboardAPI`; SwiftUI
/// remains insulated from generated transport types.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package composition and tests can use it;
/// external apps cannot bypass the app-owned boundary.
///
/// Reuses `Components.Schemas.DashboardOverview.asDomain()` (and nested
/// Money / SyncFreshness / CertificateExpiryAlert mappers).
///
/// Live URLSession parity is proven for the shipping iOS Overview flow.
package struct OpenAPIGetDashboardFacade: Sendable {
    package typealias GetDashboardOperation = @Sendable (
        Operations.GetDashboard.Input
    ) async throws -> Operations.GetDashboard.Output

    private let get: GetDashboardOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetDashboardOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getDashboard($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.dashboard`.
    package func dashboard() async throws -> DashboardOverviewDTO {
        let output = try await get(.init())
        return try output.asDashboardOverviewDTO()
    }
}

extension Operations.GetDashboard.Output {
    /// Maps a generated getDashboard output into the hand-written DTO.
    package func asDashboardOverviewDTO() throws -> DashboardOverviewDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
