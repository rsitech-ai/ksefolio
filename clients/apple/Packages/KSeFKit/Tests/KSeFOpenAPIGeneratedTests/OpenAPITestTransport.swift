import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Thin offline `ClientTransport` for OpenAPI façade e2e units (no network).
///
/// Returns canned bytes for any operation. Not a live-call-parity claim —
/// inject into `OpenAPILiveClientFactory.makeClient(transport:)` only in tests.
///
/// Optional `contentDisposition` covers binary façades that map
/// `Content-Disposition` → filename (`getInvoiceSource` /
/// `downloadExportArtifact`).
struct OpenAPITestTransport: ClientTransport {
    let status: HTTPResponse.Status
    let body: Data
    let contentType: String
    let contentDisposition: String?
    let onSend: (@Sendable (HTTPRequest, String) -> Void)?

    init(
        status: HTTPResponse.Status = .ok,
        body: Data,
        contentType: String = "application/json",
        contentDisposition: String? = nil,
        onSend: (@Sendable (HTTPRequest, String) -> Void)? = nil
    ) {
        self.status = status
        self.body = body
        self.contentType = contentType
        self.contentDisposition = contentDisposition
        self.onSend = onSend
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        onSend?(request, operationID)
        var response = HTTPResponse(status: status)
        response.headerFields[.contentType] = contentType
        if let contentDisposition {
            response.headerFields[.contentDisposition] = contentDisposition
        }
        return (response, HTTPBody(self.body))
    }
}
