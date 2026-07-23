import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getInvoiceSource output → same `(Data, filename?)`
/// as hand-written `downloadInvoiceSource`.
struct OpenAPIGetInvoiceSourceFacadeTests {
    private static let sourceBytes = Data("<Faktura>FV/2026/001</Faktura>".utf8)

    @Test func facadeStubCallSiteMapsToSameSourceDTO() async throws {
        let facade = OpenAPIGetInvoiceSourceFacade { input in
            #expect(input.path.invoiceID == "inv-1")
            return .ok(
                .init(
                    headers: .init(
                        contentDisposition: "attachment; filename=\"inv-1.xml\""
                    ),
                    body: .xml(HTTPBody(Self.sourceBytes))
                )
            )
        }

        let source = try await facade.downloadInvoiceSource(
            id: InvoiceID(rawValue: "inv-1")
        )
        #expect(source.data == Self.sourceBytes)
        #expect(source.filename == "inv-1.xml")
    }

    @Test func facadeStubBinaryBodyMapsWithoutFilename() async throws {
        let facade = OpenAPIGetInvoiceSourceFacade { _ in
            .ok(.init(body: .binary(HTTPBody(Self.sourceBytes))))
        }

        let source = try await facade.downloadInvoiceSource(
            id: InvoiceID(rawValue: "inv-2")
        )
        #expect(source.data == Self.sourceBytes)
        #expect(source.filename == nil)
    }

    @Test func facadeMapsForbiddenOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No invoice.export_raw",
            traceID: "trace-source-403"
        )
        let facade = OpenAPIGetInvoiceSourceFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.downloadInvoiceSource(id: InvoiceID(rawValue: "inv-1"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "No invoice.export_raw")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsNotFoundOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "invoice.not_found",
            detail: "Invoice or source not found",
            traceID: "trace-source-404"
        )
        let facade = OpenAPIGetInvoiceSourceFacade { _ in
            .notFound(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.downloadInvoiceSource(id: InvoiceID(rawValue: "missing"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.unauthorized",
            detail: "Missing bearer",
            traceID: "trace-source-1"
        )
        let facade = OpenAPIGetInvoiceSourceFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.downloadInvoiceSource(id: InvoiceID(rawValue: "inv-1"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
