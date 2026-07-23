import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/invoices`.
///
/// Construct this type explicitly (or wrap a generated `Client`). Apps and
/// `KSeFAppSupport` do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.listInvoices` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// ponytail: ceiling — `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more operations,
/// then decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIListInvoicesFacade: Sendable {
    package typealias ListInvoicesOperation = @Sendable (
        Operations.ListInvoices.Input
    ) async throws -> Operations.ListInvoices.Output

    private let list: ListInvoicesOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(list: @escaping ListInvoicesOperation) {
        self.list = list
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.listInvoices($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.listInvoices`.
    package func listInvoices(
        cursor: String? = nil,
        limit: Int? = nil,
        direction: InvoiceDirection? = nil
    ) async throws -> InvoicePageDTO {
        let output = try await list(
            .init(query: .init(
                cursor: cursor,
                limit: limit,
                direction: try direction.map(Self.queryDirection(from:))
            ))
        )
        return try output.asInvoicePageDTO()
    }

    private static func queryDirection(
        from direction: InvoiceDirection
    ) throws -> Operations.ListInvoices.Input.Query.DirectionPayload {
        guard let mapped = Operations.ListInvoices.Input.Query.DirectionPayload(
            rawValue: direction.rawValue
        ) else {
            throw OpenAPIMappingError.unsupportedInvoiceDirection(direction.rawValue)
        }
        return mapped
    }
}

extension Operations.ListInvoices.Output {
    /// Maps a generated listInvoices output into the hand-written page DTO.
    package func asInvoicePageDTO() throws -> InvoicePageDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
