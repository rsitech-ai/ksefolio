import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getBankTransaction output → same domain as hand-written path.
struct OpenAPIGetBankTransactionFacadeTests {
    /// Fields present on both generated and hand-written schemas (includes availableAmount).
    private static let bankTransactionJSON = Data(
        """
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
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDomain() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.BankTransactionSummary.self,
            from: Self.bankTransactionJSON
        )
        let handwritten = try JSONDecoder().decode(
            BankTransactionSummary.self,
            from: Self.bankTransactionJSON
        )

        let facade = OpenAPIGetBankTransactionFacade { input in
            #expect(input.path.bankTransactionID == "btx-1")
            return .ok(.init(body: .json(generated)))
        }

        let tx = try await facade.bankTransaction(
            id: BankTransactionID(rawValue: "btx-1")
        )
        #expect(tx == handwritten)
        #expect(tx.remittance == "FV/1")
        #expect(tx.availableAmount == tx.amount)
    }

    @Test func facadeMapsNotFoundOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "bank.not_found",
            detail: "Unknown bank transaction or wrong organization",
            traceID: "trace-bank-404"
        )
        let facade = OpenAPIGetBankTransactionFacade { _ in
            .notFound(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.bankTransaction(id: BankTransactionID(rawValue: "missing"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "Unknown bank transaction or wrong organization")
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
            traceID: "trace-bank-get-1"
        )
        let facade = OpenAPIGetBankTransactionFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.bankTransaction(id: BankTransactionID(rawValue: "btx-1"))
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
