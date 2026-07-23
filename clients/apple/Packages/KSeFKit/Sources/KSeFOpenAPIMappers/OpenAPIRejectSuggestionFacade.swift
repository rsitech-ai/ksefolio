import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the fourth mutating write spike:
/// `POST /v1/reconciliation/suggestions/{suggestionID}/reject`
/// (`rejectReconciliationSuggestion` — hand-written call-site
/// `rejectSuggestion`).
///
/// First financial recon/settlement write on the generated path (Review
/// reject). Maps path `suggestionID` + `Idempotency-Key` + review body →
/// `ReconciliationReviewResultDTO`; explicit `409` + default problem →
/// `APIError.problem`. Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.rejectSuggestion`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ReconciliationReviewResult.asDomain()`.
///
/// ponytail: ceiling — fourth write-op façade (recon reject). Fifth write is
/// `OpenAPIConfirmSuggestionFacade`; sixth is
/// `OpenAPICreateManualSettlementFacade`. revokeSession / other mutating
/// writes + SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists
/// but no live URLSession call parity; inject a stub or a preconfigured
/// `Client` when experimenting. Upgrade: token-provider middleware + more
/// write ops, then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIRejectSuggestionFacade: Sendable {
    package typealias RejectSuggestionOperation = @Sendable (
        Operations.RejectReconciliationSuggestion.Input
    ) async throws -> Operations.RejectReconciliationSuggestion.Output

    private let reject: RejectSuggestionOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(reject: @escaping RejectSuggestionOperation) {
        self.reject = reject
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.rejectReconciliationSuggestion($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.rejectSuggestion(...)`.
    package func rejectSuggestion(
        id: SuggestionID,
        expectedResourceVersion: String,
        reason: String? = nil,
        idempotencyKey: UUID? = nil
    ) async throws -> ReconciliationReviewResultDTO {
        let output = try await reject(
            .init(
                path: .init(suggestionID: id.rawValue),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(
                    .init(
                        expectedResourceVersion: expectedResourceVersion,
                        reason: reason
                    )
                )
            )
        )
        return try output.asReconciliationReviewResultDTO()
    }
}

extension Operations.RejectReconciliationSuggestion.Output {
    /// Maps a generated rejectReconciliationSuggestion output into the
    /// hand-written review result DTO.
    package func asReconciliationReviewResultDTO() throws -> ReconciliationReviewResultDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .conflict(conflict):
            throw APIError.problem(try conflict.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
