import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for one read-only call: `GET /v1/invoices/{invoiceID}`.
///
/// Construct this type explicitly (or wrap a generated `Client`).
/// `KSeFAppSupport` ships this façade behind its app-owned `InvoiceDetailAPI`
/// boundary; generated transport types do not escape into SwiftUI.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.InvoiceDetail.asDomain()`.
///
package struct OpenAPIGetInvoiceFacade: Sendable {
    package typealias GetInvoiceOperation = @Sendable (
        Operations.GetInvoice.Input
    ) async throws -> Operations.GetInvoice.Output

    private let get: GetInvoiceOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetInvoiceOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getInvoice($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.invoice(id:)`.
    package func invoice(id: InvoiceID) async throws -> InvoiceDetailDTO {
        let output = try await get(
            .init(path: .init(invoiceID: id.rawValue))
        )
        return try output.asInvoiceDetailDTO()
    }
}

extension Operations.GetInvoice.Output {
    /// Maps a generated getInvoice output into the hand-written detail DTO.
    package func asInvoiceDetailDTO() throws -> InvoiceDetailDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
