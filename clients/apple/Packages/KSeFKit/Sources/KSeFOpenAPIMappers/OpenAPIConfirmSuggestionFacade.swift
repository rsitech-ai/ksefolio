import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the fifth mutating write spike:
/// `POST /v1/reconciliation/suggestions/{suggestionID}/confirm`
/// (`confirmReconciliationSuggestion` — hand-written call-site
/// `confirmSuggestion`).
///
/// Second financial recon/settlement write on the generated path (Review
/// confirm; sibling of `OpenAPIRejectSuggestionFacade`). Maps path
/// `suggestionID` + `Idempotency-Key` + review body (optional partial
/// `amount`) → `ReconciliationReviewResultDTO`; explicit `409` + default
/// problem → `APIError.problem`. Construct this type explicitly (or wrap a
/// generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.confirmSuggestion`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ReconciliationReviewResult.asDomain()`.
///
/// ponytail: ceiling — fifth write-op façade (recon confirm; partial
/// amount mapped as generated Money). Sixth write is
/// `OpenAPICreateManualSettlementFacade`. revokeSession / other mutating
/// writes + SSE still hand-written. `OpenAPIAuthMiddleware` sketch exists
/// but no live URLSession call parity; inject a stub or a preconfigured
/// `Client` when experimenting. Upgrade: token-provider middleware + more
/// write ops, then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIConfirmSuggestionFacade: Sendable {
    package typealias ConfirmSuggestionOperation = @Sendable (
        Operations.ConfirmReconciliationSuggestion.Input
    ) async throws -> Operations.ConfirmReconciliationSuggestion.Output

    private let confirm: ConfirmSuggestionOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(confirm: @escaping ConfirmSuggestionOperation) {
        self.confirm = confirm
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.confirmReconciliationSuggestion($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.confirmSuggestion(...)`.
    package func confirmSuggestion(
        id: SuggestionID,
        expectedResourceVersion: String,
        reason: String? = nil,
        amount: Money? = nil,
        idempotencyKey: UUID? = nil
    ) async throws -> ReconciliationReviewResultDTO {
        let output = try await confirm(
            .init(
                path: .init(suggestionID: id.rawValue),
                headers: .init(
                    idempotencyKey: (idempotencyKey ?? UUID()).uuidString
                ),
                body: .json(
                    .init(
                        expectedResourceVersion: expectedResourceVersion,
                        reason: reason,
                        amount: amount.map { money in
                            .init(
                                value1: .init(
                                    amount: money.rawAmount,
                                    currency: money.currency.rawValue
                                )
                            )
                        }
                    )
                )
            )
        )
        return try output.asReconciliationReviewResultDTO()
    }
}

extension Operations.ConfirmReconciliationSuggestion.Output {
    /// Maps a generated confirmReconciliationSuggestion output into the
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
