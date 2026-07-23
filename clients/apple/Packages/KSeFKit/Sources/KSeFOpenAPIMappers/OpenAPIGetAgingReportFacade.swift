import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/reports/aging` (`getAgingReport`).
///
/// Authoritative receivables/payables aging buckets (`dashboard.read`).
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.agingReport` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.AgingReport.asDomain()` (and nested
/// AgingSide / AgingBucket mappers).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIGetAgingReportFacade: Sendable {
    package typealias GetAgingReportOperation = @Sendable (
        Operations.GetAgingReport.Input
    ) async throws -> Operations.GetAgingReport.Output

    private let get: GetAgingReportOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetAgingReportOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getAgingReport($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.agingReport`.
    package func agingReport() async throws -> AgingReportDTO {
        let output = try await get(.init())
        return try output.asAgingReportDTO()
    }
}

extension Operations.GetAgingReport.Output {
    /// Maps a generated getAgingReport output into the hand-written DTO.
    package func asAgingReportDTO() throws -> AgingReportDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
