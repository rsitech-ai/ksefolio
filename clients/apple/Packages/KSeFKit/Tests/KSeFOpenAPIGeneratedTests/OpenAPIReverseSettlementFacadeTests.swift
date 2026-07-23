import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: seventh mutating write — reverseSettlement (append-only
/// settlement reverse) path + body + idempotency + problem / conflict.
///
/// Second settlement-ledger write on the generated path. Hand-written
/// `KSeFAPIClient.reverseSettlement` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPIReverseSettlementFacadeTests {
    private static let resultJSON = Data(
        """
        {
          "settlementEventID": "22222222-2222-2222-2222-222222222222",
          "reversesEventID": "11111111-1111-1111-1111-111111111111",
          "invoiceID": "inv-1",
          "amount": { "amount": "40.00", "currency": "PLN" },
          "paymentState": "unpaid",
          "openAmount": { "amount": "100.00", "currency": "PLN" },
          "resourceVersion": "4"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.SettlementReverseResult.self,
            from: Self.resultJSON
        )
        let handwritten = try JSONDecoder().decode(
            SettlementReverseResultDTO.self,
            from: Self.resultJSON
        )
        let key = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!

        let facade = OpenAPIReverseSettlementFacade { input in
            #expect(input.path.settlementID == "evt-1")
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.reason == "duplicate entry")
            #expect(body.expectedResourceVersion == "3")
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.reverseSettlement(
            id: "evt-1",
            reason: "duplicate entry",
            expectedResourceVersion: "3",
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.reversesEventID == "11111111-1111-1111-1111-111111111111")
        #expect(result.paymentState == .unpaid)
        #expect(result.resourceVersion == "4")
    }

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT",
            detail: "Resource version conflict",
            traceID: "trace-rev-conflict"
        )
        let facade = OpenAPIReverseSettlementFacade { _ in
            .conflict(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.reverseSettlement(
                id: "evt-stale",
                reason: "undo",
                expectedResourceVersion: "1"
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
            code: "settlement.reverse_denied",
            detail: "Missing settlement.reverse",
            traceID: "trace-rev-1"
        )
        let facade = OpenAPIReverseSettlementFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.reverseSettlement(
                id: "evt-1",
                reason: "undo",
                expectedResourceVersion: "1"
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
