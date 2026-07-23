import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the nineteenth mutating write spike:
/// `POST /v1/jobs/{jobID}/requeue` (`requeueDeadLetterJob`).
///
/// Preferred sibling of `OpenAPIListDeadLetterJobsFacade` — ops-facing dead-
/// letter requeue (`jobs.dead_letters`; attempt reset to pending). Maps path
/// `jobID` + `Idempotency-Key` → `RequeuedJobDTO`; explicit `403` / `404` +
/// default problem → `APIError.problem`. Construct this type explicitly (or
/// wrap a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.requeueDeadLetterJob`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.RequeuedJob.asDomain()`. No request body
/// (contract has none). Twentieth write is `OpenAPIPutClientPolicyFacade`
/// (last safe mutating write; credential/auth / KSeF connection manage held
/// out).
///
/// ponytail: ceiling — nineteenth write-op façade only (dead-letter requeue;
/// path jobID + Idempotency-Key + `200` / explicit `403` / `404` / default
/// problem). Twentieth write is `OpenAPIPutClientPolicyFacade`.
/// createKsefConnection / revokeKsefConnection / credential/auth manage +
/// SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + decide whether to
/// swap behind `KSeFAPIClient`.
package struct OpenAPIRequeueDeadLetterJobFacade: Sendable {
    package typealias RequeueDeadLetterJobOperation = @Sendable (
        Operations.RequeueDeadLetterJob.Input
    ) async throws -> Operations.RequeueDeadLetterJob.Output

    private let requeue: RequeueDeadLetterJobOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(requeue: @escaping RequeueDeadLetterJobOperation) {
        self.requeue = requeue
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.requeueDeadLetterJob($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.requeueDeadLetterJob(id:)`.
    /// Optional `idempotencyKey` matches other write façades / private
    /// hand-written `post` (always sends `Idempotency-Key`).
    package func requeueDeadLetterJob(
        id: String,
        idempotencyKey: UUID? = nil
    ) async throws -> RequeuedJobDTO {
        let output = try await requeue(
            .init(
                path: .init(jobID: id),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                )
            )
        )
        return try output.asRequeuedJobDTO()
    }
}

extension Operations.RequeueDeadLetterJob.Output {
    /// Maps a generated requeueDeadLetterJob output into the hand-written DTO.
    package func asRequeuedJobDTO() throws -> RequeuedJobDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .notFound(notFound):
            throw APIError.problem(try notFound.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
