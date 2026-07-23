import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/jobs/dead-letters`.
///
/// Ops-facing dead-letter list (`jobs.dead_letters`). Construct this type
/// explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport` do
/// **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.listDeadLetters` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.DeadLetterJobPage.asDomain()` (and per-row
/// `DeadLetterJob.asDomain()`). Maps explicit `403` (`jobs.dead_letters`
/// missing) and default problem bodies to `APIError.problem`.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListDeadLetterJobsFacade: Sendable {
    package typealias ListDeadLetterJobsOperation = @Sendable (
        Operations.ListDeadLetterJobs.Input
    ) async throws -> Operations.ListDeadLetterJobs.Output

    private let list: ListDeadLetterJobsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListDeadLetterJobsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listDeadLetterJobs($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listDeadLetters`.
    package func listDeadLetters(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> DeadLetterJobPageDTO {
        let output = try await list(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asDeadLetterJobPageDTO()
    }
}

extension Operations.ListDeadLetterJobs.Output {
    /// Maps a generated listDeadLetterJobs output into the hand-written page DTO.
    package func asDeadLetterJobPageDTO() throws -> DeadLetterJobPageDTO {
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
