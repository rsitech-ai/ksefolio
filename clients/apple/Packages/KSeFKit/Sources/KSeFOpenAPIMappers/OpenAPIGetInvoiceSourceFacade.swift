import Foundation

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import OpenAPIRuntime

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/invoices/{invoiceID}/source` (`getInvoiceSource`).
///
/// Streams raw invoice document bytes (`invoice.export_raw`). Construct this
/// type explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport`
/// do **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.downloadInvoiceSource(id:)` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Maps generated `HTTPBody` + `Content-Disposition` into the hand-written
/// `(Data, String?)` source tuple (bytes + optional filename). Maps explicit
/// `403` / `404` and default problem bodies to `APIError.problem`.
///
/// ponytail: ceiling — collects body into memory up to 32 MiB (invoice XML is
/// small; upgrade: stream to file / configurable cap). `OpenAPIAuthMiddleware`
/// sketch exists but no live URLSession call parity; inject a stub or a
/// preconfigured `Client` when experimenting. Upgrade: token-provider
/// middleware + more operations, then decide whether to swap behind
/// `KSeFAPIClient`.
package struct OpenAPIGetInvoiceSourceFacade: Sendable {
    /// Matches hand-written `downloadInvoiceSource` return shape.
    package typealias InvoiceSourceDTO = (data: Data, filename: String?)

    /// Memory ceiling when collecting generated `HTTPBody` into `Data`.
    package static let maxSourceBytes: Int = 32 * 1024 * 1024

    package typealias GetInvoiceSourceOperation = @Sendable (
        Operations.GetInvoiceSource.Input
    ) async throws -> Operations.GetInvoiceSource.Output

    private let get: GetInvoiceSourceOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(get: @escaping GetInvoiceSourceOperation) {
        self.get = get
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.getInvoiceSource($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.downloadInvoiceSource(id:)`.
    package func downloadInvoiceSource(id: InvoiceID) async throws -> InvoiceSourceDTO {
        let output = try await get(
            .init(path: .init(invoiceID: id.rawValue))
        )
        return try await output.asInvoiceSourceDTO()
    }
}

extension Operations.GetInvoiceSource.Output {
    /// Maps a generated getInvoiceSource output into the hand-written source tuple.
    package func asInvoiceSourceDTO() async throws -> OpenAPIGetInvoiceSourceFacade.InvoiceSourceDTO {
        switch self {
        case let .ok(ok):
            let httpBody: HTTPBody
            switch ok.body {
            case let .xml(body):
                httpBody = body
            case let .binary(body):
                httpBody = body
            }
            let data = try await Data(
                collecting: httpBody,
                upTo: OpenAPIGetInvoiceSourceFacade.maxSourceBytes
            )
            let filename = filenameFromContentDisposition(ok.headers.contentDisposition)
            return (data, filename)
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .notFound(notFound):
            throw APIError.problem(try notFound.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}

/// Same filename extraction as hand-written `KSeFAPIClient.downloadInvoiceSource`.
private func filenameFromContentDisposition(_ disposition: String?) -> String? {
    guard let disposition, let range = disposition.range(of: "filename=") else {
        return nil
    }
    var value = String(disposition[range.upperBound...])
    value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\";"))
    return value.isEmpty ? nil : value
}
