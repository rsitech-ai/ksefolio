import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listBankTransactions output → same DTO as hand-written path.
struct OpenAPIListBankTransactionsFacadeTests {
    /// Fields present on both generated and hand-written schemas (includes availableAmount).
    private static let bankTransactionPageJSON = Data(
        """
        {
          "transactions": [
            {
              "id": "btx-1",
              "organizationID": "org-1",
              "bookingDate": "2026-07-01",
              "amount": {"amount": "123.45", "currency": "PLN"},
              "availableAmount": {"amount": "123.45", "currency": "PLN"},
              "credit": true,
              "remittance": "FV/1",
              "counterpartyName": "Kontrahent",
              "resourceVersion": "1"
            }
          ],
          "nextCursor": "btx-1"
        }
        """.utf8
    )

    @Test func bankTransactionPageGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankTransactionPage.self,
            from: Self.bankTransactionPageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            BankTransactionPageDTO.self,
            from: Self.bankTransactionPageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.transactions.count == 1)
        #expect(mapped.nextCursor == "btx-1")
        #expect(mapped.transactions[0].availableAmount == mapped.transactions[0].amount)
    }

    /// Null end-cursor (empty / past-end page) must decode on generated path
    /// and map to hand-written `String?` — contract aligns with live server.
    @Test func bankTransactionPageNullEndCursorMapsToHandWritten() throws {
        let json = Data(
            """
            {
              "transactions": [],
              "nextCursor": null
            }
            """.utf8
        )
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankTransactionPage.self,
            from: json
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            BankTransactionPageDTO.self,
            from: json
        )
        #expect(mapped == handwritten)
        #expect(mapped.transactions.isEmpty)
        #expect(mapped.nextCursor == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let generatedPage = try JSONDecoder().decode(
            Components.Schemas.BankTransactionPage.self,
            from: Self.bankTransactionPageJSON
        )
        let handwritten = try JSONDecoder().decode(
            BankTransactionPageDTO.self,
            from: Self.bankTransactionPageJSON
        )

        let facade = OpenAPIListBankTransactionsFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 50)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.listBankTransactions(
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
            detail: "No bank.read",
            traceID: "trace-bank-1"
        )
        let facade = OpenAPIListBankTransactionsFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listBankTransactions()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
