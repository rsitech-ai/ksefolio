import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getClientChanges output → same DTO as hand-written path.
///
/// Exercises `ChangePage.asDomain()` / `Change.asDomain()` (payload oneOf →
/// `JSONValue?` via encode→decode).
struct OpenAPIGetClientChangesFacadeTests {
    private static let changePageJSON = Data(
        """
        {
          "changes": [
            {
              "sequence": 7,
              "resourceType": "invoice",
              "resourceID": "inv-1",
              "operation": "upsert",
              "resourceVersion": "v3",
              "payload": {
                "id": "inv-1",
                "organizationID": "org-1",
                "direction": "receivable",
                "counterpartyName": "Beta Handel SA",
                "invoiceNumber": "FV/2026/001",
                "issueDate": "2026-06-15",
                "grossAmount": {"amount": "1230.00", "currency": "PLN"},
                "openAmount": {"amount": "0.00", "currency": "PLN"},
                "paymentState": "paid",
                "resourceVersion": "v3"
              }
            },
            {
              "sequence": 8,
              "resourceType": "invoice",
              "resourceID": "inv-2",
              "operation": "delete",
              "resourceVersion": "v4"
            }
          ],
          "nextCursor": "8",
          "highWaterMark": "8"
        }
        """.utf8
    )

    @Test func changePageGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ChangePage.self,
            from: Self.changePageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ChangePageDTO.self,
            from: Self.changePageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.changes.count == 2)
        #expect(mapped.nextCursor == "8")
        #expect(mapped.highWaterMark == "8")
        #expect(mapped.changes[0].operation == "upsert")
        #expect(mapped.changes[1].payload == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generatedPage = try JSONDecoder().decode(
            Components.Schemas.ChangePage.self,
            from: Self.changePageJSON
        )
        let handwritten = try JSONDecoder().decode(
            ChangePageDTO.self,
            from: Self.changePageJSON
        )

        let facade = OpenAPIGetClientChangesFacade { input in
            #expect(input.query.cursor == "cursor-7")
            #expect(input.query.limit == 200)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.changesPage(after: "cursor-7", limit: 200)
        #expect(page == handwritten)
        #expect(page.changes[0].resourceID == "inv-1")
        #expect(page.changes[1].operation == "delete")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No change feed access",
            traceID: "trace-changes-1"
        )
        let facade = OpenAPIGetClientChangesFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.changesPage(after: nil, limit: 50)
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "No change feed access")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
