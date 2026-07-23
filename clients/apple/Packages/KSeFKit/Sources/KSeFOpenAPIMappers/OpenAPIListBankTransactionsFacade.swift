import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/bank-transactions`.
///
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.listBankTransactions` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.BankTransactionPage.asDomain()` (and per-row
/// `BankTransactionSummary.asDomain()`).
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListBankTransactionsFacade: Sendable {
    package typealias ListBankTransactionsOperation = @Sendable (
        Operations.ListBankTransactions.Input
    ) async throws -> Operations.ListBankTransactions.Output

    private let list: ListBankTransactionsOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListBankTransactionsOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listBankTransactions($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listBankTransactions`.
    package func listBankTransactions(
        cursor: String? = nil,
        limit: Int? = nil
    ) async throws -> BankTransactionPageDTO {
        let output = try await list(
            .init(query: .init(cursor: cursor, limit: limit))
        )
        return try output.asBankTransactionPageDTO()
    }
}

extension Operations.ListBankTransactions.Output {
    /// Maps a generated listBankTransactions output into the hand-written page DTO.
    package func asBankTransactionPageDTO() throws -> BankTransactionPageDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
