import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/bank-transactions/{bankTransactionID}` (`getBankTransaction`).
///
/// Org-scoped bank transaction by id (same shape as list items). Used when
/// reconciliation detail has a suggestion but the bank side is missing from
/// the local cache / first list page. `KSeFAppSupport` ships this façade behind
/// its app-owned `BankTransactionAPI` boundary; generated transport types do
/// not escape into SwiftUI.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.BankTransactionSummary.asDomain()` (detail ≡
/// list-item summary). Maps explicit `404` (unknown tx / wrong org) and
/// default problem bodies to `APIError.problem`.
///
package struct OpenAPIGetBankTransactionFacade: Sendable {
    package typealias GetBankTransactionOperation = @Sendable (
        Operations.GetBankTransaction.Input
    ) async throws -> Operations.GetBankTransaction.Output

    private let get: GetBankTransactionOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetBankTransactionOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getBankTransaction($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.bankTransaction(id:)`.
    package func bankTransaction(id: BankTransactionID) async throws -> BankTransactionSummary {
        let output = try await get(
            .init(path: .init(bankTransactionID: id.rawValue))
        )
        return try output.asBankTransactionSummary()
    }
}

extension Operations.GetBankTransaction.Output {
    /// Maps a generated getBankTransaction output into the hand-written domain type.
    package func asBankTransactionSummary() throws -> BankTransactionSummary {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .notFound(notFound):
            throw APIError.problem(try notFound.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
