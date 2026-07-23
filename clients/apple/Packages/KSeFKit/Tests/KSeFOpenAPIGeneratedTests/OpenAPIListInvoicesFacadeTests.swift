import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listInvoices output → same DTO as hand-written path.
struct OpenAPIListInvoicesFacadeTests {
    private static let invoicePageJSON = Data(
        """
        {
          "invoices": [
            {
              "id": "inv-1",
              "organizationID": "org-1",
              "direction": "receivable",
              "counterpartyName": "Beta Handel SA",
              "invoiceNumber": "FV/2026/001",
              "issueDate": "2026-06-15",
              "dueDate": "2026-07-15",
              "grossAmount": {"amount": "1230.00", "currency": "PLN"},
              "openAmount": {"amount": "1230.00", "currency": "PLN"},
              "paymentState": "unpaid",
              "resourceVersion": "v1"
            }
          ],
          "nextCursor": "cursor-2"
        }
        """.utf8
    )

    @Test func invoicePageGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.InvoicePage.self,
            from: Self.invoicePageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            InvoicePageDTO.self,
            from: Self.invoicePageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.invoices.count == 1)
        #expect(mapped.nextCursor == "cursor-2")
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generatedPage = try JSONDecoder().decode(
            Components.Schemas.InvoicePage.self,
            from: Self.invoicePageJSON
        )
        let handwritten = try JSONDecoder().decode(
            InvoicePageDTO.self,
            from: Self.invoicePageJSON
        )

        let facade = OpenAPIListInvoicesFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 25)
            #expect(input.query.direction == .receivable)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.listInvoices(
            cursor: "cursor-1",
            limit: 25,
            direction: .receivable
        )
        #expect(page == handwritten)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No invoice.read",
            traceID: "trace-1"
        )
        let facade = OpenAPIListInvoicesFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listInvoices()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeRejectsUnknownDirectionOnClosedQueryEnum() async throws {
        let facade = OpenAPIListInvoicesFacade { _ in
            Issue.record("should not call operation")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedInvoiceDirection("inbound")) {
            _ = try await facade.listInvoices(direction: .unknown(rawValue: "inbound"))
        }
    }
}
