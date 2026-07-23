import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: seventeenth mutating write — createSplitAllocations
/// (one-to-many bank payment allocation) body + idempotency + problem /
/// conflict.
///
/// Closest remaining financial-recon settlement write after revokeSession.
/// Hand-written `KSeFAPIClient.createSplitAllocations` stays shipping
/// default; apps unlinked. Write path extended, not cutover.
struct OpenAPICreateSplitAllocationsFacadeTests {
    private static let resultJSON = Data(
        """
        {
          "bankTransactionID": "btx-1",
          "allocatedTotal": { "amount": "100.00", "currency": "PLN" },
          "availableAmount": { "amount": "0.00", "currency": "PLN" },
          "bankTransactionResourceVersion": "5",
          "lines": [
            {
              "settlementEventID": "se-split-1",
              "invoiceID": "inv-1",
              "amount": { "amount": "60.00", "currency": "PLN" },
              "paymentState": "partiallyPaid",
              "openAmount": { "amount": "40.00", "currency": "PLN" },
              "excessAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "3"
            },
            {
              "settlementEventID": "se-split-2",
              "invoiceID": "inv-2",
              "amount": { "amount": "40.00", "currency": "PLN" },
              "paymentState": "paid",
              "openAmount": { "amount": "0.00", "currency": "PLN" },
              "excessAmount": { "amount": "0.00", "currency": "PLN" },
              "resourceVersion": "2"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubMapsBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.SplitAllocationResult.self,
            from: Self.resultJSON
        )
        let handwritten = try JSONDecoder().decode(
            SplitAllocationResultDTO.self,
            from: Self.resultJSON
        )
        let key = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let amount1 = try #require(Money(rawAmount: "60.00", currency: .pln))
        let amount2 = try #require(Money(rawAmount: "40.00", currency: .pln))

        let facade = OpenAPICreateSplitAllocationsFacade { input in
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.bankTransactionID == "btx-1")
            #expect(body.expectedBankTransactionResourceVersion == "4")
            #expect(body.note == "split pay")
            #expect(body.lines.count == 2)
            #expect(body.lines[0].invoiceID == "inv-1")
            #expect(body.lines[0].amount.amount == "60.00")
            #expect(body.lines[0].amount.currency == "PLN")
            #expect(body.lines[0].expectedResourceVersion == "2")
            #expect(body.lines[0].allowOverpayment == false)
            #expect(body.lines[1].invoiceID == "inv-2")
            #expect(body.lines[1].amount.amount == "40.00")
            #expect(body.lines[1].allowOverpayment == true)
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.createSplitAllocations(
            SplitAllocationRequestDTO(
                bankTransactionID: "btx-1",
                expectedBankTransactionResourceVersion: "4",
                lines: [
                    SplitAllocationLineDTO(
                        invoiceID: "inv-1",
                        amount: amount1,
                        expectedResourceVersion: "2",
                        allowOverpayment: false
                    ),
                    SplitAllocationLineDTO(
                        invoiceID: "inv-2",
                        amount: amount2,
                        expectedResourceVersion: "1",
                        allowOverpayment: true
                    ),
                ],
                note: "split pay"
            ),
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.lines.count == 2)
        #expect(result.lines[0].paymentState == .partiallyPaid)
        #expect(result.lines[1].paymentState == .paid)
        #expect(result.bankTransactionResourceVersion == "5")
    }

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT",
            detail: "Bank or invoice resource version conflict",
            traceID: "trace-split-conflict"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateSplitAllocationsFacade { _ in
            .conflict(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createSplitAllocations(
                SplitAllocationRequestDTO(
                    bankTransactionID: "btx-stale",
                    expectedBankTransactionResourceVersion: "1",
                    lines: [
                        SplitAllocationLineDTO(
                            invoiceID: "inv-1",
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
            traceID: "trace-split-1"
        )
        let amount = try #require(Money(rawAmount: "10.00", currency: .pln))
        let facade = OpenAPICreateSplitAllocationsFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createSplitAllocations(
                SplitAllocationRequestDTO(
                    bankTransactionID: "btx-1",
                    expectedBankTransactionResourceVersion: "1",
                    lines: [
                        SplitAllocationLineDTO(
                            invoiceID: "inv-1",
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
