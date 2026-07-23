import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated
import OpenAPIRuntime

/// Opt-in generated-client façade for one read-only call:
/// `GET /v1/exports/download/{downloadToken}` (`downloadExportArtifact`).
///
/// Streams completed privacy-export bytes (`application/json` or
/// `application/zip`). Construct this type explicitly (or wrap a generated
/// `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.downloadExportArtifact(downloadToken:)` remains the
/// shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Maps generated body cases + optional `Content-Disposition` into the
/// hand-written `(Data, String?)` download tuple (bytes + optional filename).
/// Live server always sends disposition; contract header is optional so
/// clients tolerate omission (same pattern as `getInvoiceSource`). Maps
/// default problem bodies to `APIError.problem` (no explicit `403` / `404`
/// in the contract).
///
/// ponytail: ceiling — collects body into memory up to 32 MiB (exports can be
/// larger; upgrade: stream to file / configurable cap). `application/json`
/// arrives as `Swift.String` (generator binary-under-json quirk); live decode
/// of object JSON as `String` may fail — hand-written path reads raw bytes.
/// `OpenAPIAuthMiddleware` sketch exists but no live URLSession call parity;
/// inject a stub or a preconfigured `Client` when experimenting. Upgrade:
/// token-provider middleware + more operations, then decide whether to swap
/// behind `KSeFAPIClient`.
package struct OpenAPIDownloadExportArtifactFacade: Sendable {
    /// Matches hand-written `downloadExportArtifact` return shape.
    package typealias ExportArtifactDTO = (data: Data, filename: String?)

    /// Memory ceiling when collecting generated `HTTPBody` into `Data`.
    package static let maxArtifactBytes: Int = 32 * 1024 * 1024

    package typealias DownloadExportArtifactOperation = @Sendable (
        Operations.DownloadExportArtifact.Input
    ) async throws -> Operations.DownloadExportArtifact.Output

    private let download: DownloadExportArtifactOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(download: @escaping DownloadExportArtifactOperation) {
        self.download = download
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.downloadExportArtifact($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.downloadExportArtifact(downloadToken:)`.
    package func downloadExportArtifact(downloadToken: String) async throws -> ExportArtifactDTO {
        let output = try await download(
            .init(path: .init(downloadToken: downloadToken))
        )
        return try await output.asExportArtifactDTO()
    }
}

extension Operations.DownloadExportArtifact.Output {
    /// Maps a generated downloadExportArtifact output into the hand-written
    /// download tuple (bytes + optional filename from `Content-Disposition`).
    package func asExportArtifactDTO() async throws -> OpenAPIDownloadExportArtifactFacade.ExportArtifactDTO {
        switch self {
        case let .ok(ok):
            let data: Data
            switch ok.body {
            case let .json(string):
                // Generator models application/json binary as String; hand-written
                // path returns raw response bytes — utf8 is the stub / spike stand-in.
                data = Data(string.utf8)
            case let .applicationZip(httpBody):
                data = try await Data(
                    collecting: httpBody,
                    upTo: OpenAPIDownloadExportArtifactFacade.maxArtifactBytes
                )
            }
            let filename = filenameFromContentDisposition(ok.headers.contentDisposition)
            return (data, filename)
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}

/// Same filename extraction as hand-written `KSeFAPIClient.downloadExportArtifact`.
private func filenameFromContentDisposition(_ disposition: String?) -> String? {
    guard let disposition, let range = disposition.range(of: "filename=") else {
        return nil
    }
    var value = String(disposition[range.upperBound...])
    value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\";"))
    return value.isEmpty ? nil : value
}
