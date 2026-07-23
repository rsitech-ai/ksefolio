import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listReconciliationInbox output → same DTO as hand-written path.
struct OpenAPIListReconciliationInboxFacadeTests {
    /// Fields present on both generated and hand-written schemas.
    private static let reconciliationInboxPageJSON = Data(
        """
        {
          "suggestions": [
            {
              "id": "sug-1",
              "bankTransactionID": "btx-1",
              "invoiceID": "inv-1",
              "confidence": 100,
              "engineVersion": "v1",
              "features": [
                {"code": "EXACT_INVOICE_NUMBER", "points": 60},
                {"code": "EXACT_OPEN_AMOUNT", "points": 40}
              ],
              "proposedAmount": {"amount": "1230.00", "currency": "PLN"},
              "resourceVersion": "1"
            }
          ],
          "nextCursor": "sug-1"
        }
        """.utf8
    )

    @Test func reconciliationInboxPageGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ReconciliationInboxPage.self,
            from: Self.reconciliationInboxPageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ReconciliationInboxPageDTO.self,
            from: Self.reconciliationInboxPageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.suggestions.count == 1)
        #expect(mapped.nextCursor == "sug-1")
        #expect(mapped.suggestions[0].id.rawValue == "sug-1")
    }

    /// Null end-cursor (empty / past-end page) must decode on generated path
    /// and map to hand-written `String?` — contract aligns with live server.
    @Test func reconciliationInboxPageNullEndCursorMapsToHandWritten() throws {
        let json = Data(
            """
            {
              "suggestions": [],
              "nextCursor": null
            }
            """.utf8
        )
        let generated = try JSONDecoder().decode(
            Components.Schemas.ReconciliationInboxPage.self,
            from: json
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            ReconciliationInboxPageDTO.self,
            from: json
        )
        #expect(mapped == handwritten)
        #expect(mapped.suggestions.isEmpty)
        #expect(mapped.nextCursor == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generatedPage = try JSONDecoder().decode(
            Components.Schemas.ReconciliationInboxPage.self,
            from: Self.reconciliationInboxPageJSON
        )
        let handwritten = try JSONDecoder().decode(
            ReconciliationInboxPageDTO.self,
            from: Self.reconciliationInboxPageJSON
        )

        let facade = OpenAPIListReconciliationInboxFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 50)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.reconciliationInbox(
            cursor: "cursor-1",
            limit: 50
        )
        #expect(page == handwritten)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No reconciliation.read",
            traceID: "trace-recon-1"
        )
        let facade = OpenAPIListReconciliationInboxFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.reconciliationInbox()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
