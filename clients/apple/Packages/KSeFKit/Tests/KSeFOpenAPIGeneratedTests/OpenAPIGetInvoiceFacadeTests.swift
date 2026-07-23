import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getInvoice output → same DTO as hand-written path.
struct OpenAPIGetInvoiceFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let invoiceDetailJSON = Data(
        """
        {
          "id": "inv-1",
          "organizationID": "org-1",
          "direction": "receivable",
          "counterpartyName": "Beta Handel SA",
          "invoiceNumber": "FV/2026/001",
          "issueDate": "2026-06-15",
          "dueDate": "2026-07-15",
          "grossAmount": {"amount": "1230.00", "currency": "PLN"},
          "openAmount": {"amount": "230.00", "currency": "PLN"},
          "paymentState": "partiallyPaid",
          "resourceVersion": "v3",
          "saleDate": "2026-06-14",
          "vatAmount": {"amount": "230.00", "currency": "PLN"},
          "bankAccounts": ["PL61109010140000071219812874"],
          "relatedInvoiceIDs": ["inv-2"],
          "relations": [
            {"invoiceID": "inv-2", "kind": "corrects", "role": "correctionOf"}
          ],
          "settlements": [
            {
              "id": "set-1",
              "kind": "allocation",
              "amount": {"amount": "1000.00", "currency": "PLN"},
              "occurredAt": "2026-07-01T10:00:00Z",
              "note": "Bank match"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.InvoiceDetail.self,
            from: Self.invoiceDetailJSON
        )
        let handwritten = try JSONDecoder().decode(
            InvoiceDetailDTO.self,
            from: Self.invoiceDetailJSON
        )

        let facade = OpenAPIGetInvoiceFacade { input in
            #expect(input.path.invoiceID == "inv-1")
            return .ok(.init(body: .json(generated)))
        }

        let detail = try await facade.invoice(id: InvoiceID(rawValue: "inv-1"))
        #expect(detail == handwritten)
        #expect(detail.summary.id.rawValue == "inv-1")
        #expect(detail.settlements?.count == 1)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "invoice.not_found",
            detail: "Unknown invoice",
            traceID: "trace-2"
        )
        let facade = OpenAPIGetInvoiceFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.invoice(id: InvoiceID(rawValue: "missing"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
