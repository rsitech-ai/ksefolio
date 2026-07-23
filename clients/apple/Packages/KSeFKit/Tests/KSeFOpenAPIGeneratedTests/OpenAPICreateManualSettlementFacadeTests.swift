import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: sixth mutating write — createManualSettlement (manual
/// settlement create) body + idempotency + problem / conflict / closed method.
///
/// First settlement-ledger write on the generated path. Hand-written
/// `KSeFAPIClient.createManualSettlement` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPICreateManualSettlementFacadeTests {
    private static let resultJSON = Data(
        """
        {
          "settlementEventID": "se-1",
          "invoiceID": "inv-1",
          "amount": { "amount": "100.00", "currency": "PLN" },
          "method": "cash",
          "paymentState": "paid",
          "openAmount": { "amount": "0.00", "currency": "PLN" },
          "excessAmount": { "amount": "0.00", "currency": "PLN" },
          "resourceVersion": "4"
        }
        """.utf8
    )

    @Test func facadeStubMapsBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ManualSettlementResult.self,
            from: Self.resultJSON
        )
        let handwritten = try JSONDecoder().decode(
            ManualSettlementResultDTO.self,
            from: Self.resultJSON
        )
        let key = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let amount = try #require(Money(rawAmount: "100.00", currency: .pln))

        let facade = OpenAPICreateManualSettlementFacade { input in
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.invoiceID == "inv-1")
            #expect(body.amount.amount == "100.00")
            #expect(body.amount.currency == "PLN")
            #expect(body.method == .cash)
            #expect(body.note == "till")
            #expect(body.expectedResourceVersion == "3")
            #expect(body.allowOverpayment == false)
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.createManualSettlement(
            ManualSettlementRequestDTO(
                invoiceID: "inv-1",
                amount: amount,
                method: "cash",
                note: "till",
                expectedResourceVersion: "3",
                allowOverpayment: false
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.paymentState == .paid)
        #expect(result.resourceVersion == "4")
    }

    @Test func facadeRejectsUnsupportedMethod() async throws {
        let amount = try #require(Money(rawAmount: "1.00", currency: .pln))
        let facade = OpenAPICreateManualSettlementFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedManualSettlementMethod("wire")) {
            _ = try await facade.createManualSettlement(
                ManualSettlementRequestDTO(
                    invoiceID: "inv-1",
                    amount: amount,
                    method: "wire",
                    expectedResourceVersion: "1"
                )
            )
        }
    }

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT",
            detail: "Resource version conflict",
            traceID: "trace-ms-conflict"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateManualSettlementFacade { _ in
            .conflict(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createManualSettlement(
                ManualSettlementRequestDTO(
                    invoiceID: "inv-stale",
                    amount: amount,
                    method: "cash",
                    expectedResourceVersion: "1"
                )
            )
            Issue.record("expected APIError.problem")
        } catch let error as APIError {
            #expect(error.isVersionConflict)
            guard case let .problem(details) = error else {
                Issue.record("expected problem case")
                return
            }
            #expect(details == problem.asDomain())
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "settlement.create_denied",
            detail: "Missing settlement.create",
            traceID: "trace-ms-1"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateManualSettlementFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createManualSettlement(
                ManualSettlementRequestDTO(
                    invoiceID: "inv-1",
                    amount: amount,
                    method: "cash",
                    expectedResourceVersion: "1"
                )
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
