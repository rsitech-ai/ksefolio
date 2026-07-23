import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: eighteenth mutating write — createCombineAllocations
/// (many-to-one bank payment allocation) body + idempotency + problem /
/// conflict.
///
/// Preferred sibling of createSplitAllocations. Hand-written
/// `KSeFAPIClient.createCombineAllocations` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPICreateCombineAllocationsFacadeTests {
    private static let resultJSON = Data(
        """
        {
          "invoiceID": "inv-1",
          "allocatedTotal": { "amount": "100.00", "currency": "PLN" },
          "openAmount": { "amount": "0.00", "currency": "PLN" },
          "excessAmount": { "amount": "0.00", "currency": "PLN" },
          "paymentState": "paid",
          "resourceVersion": "5",
          "sources": [
            {
              "settlementEventID": "se-combine-1",
              "bankTransactionID": "btx-1",
              "amount": { "amount": "60.00", "currency": "PLN" },
              "availableAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "3"
            },
            {
              "settlementEventID": "se-combine-2",
              "bankTransactionID": "btx-2",
              "amount": { "amount": "40.00", "currency": "PLN" },
              "availableAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "2"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubMapsBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.CombineAllocationResult.self,
            from: Self.resultJSON
        )
        let handwritten = try JSONDecoder().decode(
            CombineAllocationResultDTO.self,
            from: Self.resultJSON
        )
        let key = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!
        let amount1 = try #require(Money(rawAmount: "60.00", currency: .pln))
        let amount2 = try #require(Money(rawAmount: "40.00", currency: .pln))

        let facade = OpenAPICreateCombineAllocationsFacade { input in
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.invoiceID == "inv-1")
            #expect(body.expectedInvoiceResourceVersion == "4")
            #expect(body.note == "combine pay")
            #expect(body.allowOverpayment == false)
            #expect(body.sources.count == 2)
            #expect(body.sources[0].bankTransactionID == "btx-1")
            #expect(body.sources[0].amount.amount == "60.00")
            #expect(body.sources[0].amount.currency == "PLN")
            #expect(body.sources[0].expectedResourceVersion == "2")
            #expect(body.sources[1].bankTransactionID == "btx-2")
            #expect(body.sources[1].amount.amount == "40.00")
            #expect(body.sources[1].expectedResourceVersion == "1")
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.createCombineAllocations(
            CombineAllocationRequestDTO(
                invoiceID: "inv-1",
                expectedInvoiceResourceVersion: "4",
                sources: [
                    CombineAllocationSourceDTO(
                        bankTransactionID: "btx-1",
                        amount: amount1,
                        expectedResourceVersion: "2"
                    ),
                    CombineAllocationSourceDTO(
                        bankTransactionID: "btx-2",
                        amount: amount2,
                        expectedResourceVersion: "1"
                    ),
                ],
                note: "combine pay",
                allowOverpayment: false
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.sources.count == 2)
        #expect(result.paymentState == .paid)
        #expect(result.resourceVersion == "5")
    }

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT",
            detail: "Invoice or bank resource version conflict",
            traceID: "trace-combine-conflict"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateCombineAllocationsFacade { _ in
            .conflict(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createCombineAllocations(
                CombineAllocationRequestDTO(
                    invoiceID: "inv-stale",
                    expectedInvoiceResourceVersion: "1",
                    sources: [
                        CombineAllocationSourceDTO(
                            bankTransactionID: "btx-1",
                            amount: amount,
                            expectedResourceVersion: "1"
                        ),
                        CombineAllocationSourceDTO(
                            bankTransactionID: "btx-2",
                            amount: amount,
                            expectedResourceVersion: "1"
                        ),
                    ]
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
            traceID: "trace-combine-1"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateCombineAllocationsFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createCombineAllocations(
                CombineAllocationRequestDTO(
                    invoiceID: "inv-1",
                    expectedInvoiceResourceVersion: "1",
                    sources: [
                        CombineAllocationSourceDTO(
                            bankTransactionID: "btx-1",
                            amount: amount,
                            expectedResourceVersion: "1"
                        ),
                        CombineAllocationSourceDTO(
                            bankTransactionID: "btx-2",
                            amount: amount,
                            expectedResourceVersion: "1"
                        ),
                    ]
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
