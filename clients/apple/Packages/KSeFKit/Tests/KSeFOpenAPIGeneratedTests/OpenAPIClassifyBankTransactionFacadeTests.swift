import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: eighth mutating write — classifyBankTransaction (bank-tx
/// classify without settlement) path + body + idempotency + problem /
/// conflict / closed reason.
///
/// Closest remaining mutating write after settlement reverse. Hand-written
/// `KSeFAPIClient.classifyBankTransaction` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPIClassifyBankTransactionFacadeTests {
    private static let resultJSON = Data(
        """
        {
          "bankTransactionID": "11111111-1111-1111-1111-111111111111",
          "classification": "duplicate",
          "classificationNote": null,
          "availableAmount": { "amount": "0.00", "currency": "PLN" },
          "resourceVersion": "5"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ClassifyBankTransactionResult.self,
            from: Self.resultJSON
        )
        let handwritten = try JSONDecoder().decode(
            ClassifyBankTransactionResultDTO.self,
            from: Self.resultJSON
        )
        let key = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!

        let facade = OpenAPIClassifyBankTransactionFacade { input in
            #expect(input.path.bankTransactionID == "11111111-1111-1111-1111-111111111111")
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.reason == .duplicate)
            #expect(body.note == nil)
            #expect(body.expectedResourceVersion == "4")
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.classifyBankTransaction(
            id: BankTransactionID(rawValue: "11111111-1111-1111-1111-111111111111"),
            reason: "duplicate",
            expectedResourceVersion: "4",
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.classification == "duplicate")
        #expect(result.resourceVersion == "5")
    }

    @Test func facadeRejectsUnsupportedReason() async throws {
        let facade = OpenAPIClassifyBankTransactionFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedClassifyBankTransactionReason("spam")) {
            _ = try await facade.classifyBankTransaction(
                id: BankTransactionID(rawValue: "btx-1"),
                reason: "spam",
                expectedResourceVersion: "1"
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
            traceID: "trace-classify-conflict"
        )
        let facade = OpenAPIClassifyBankTransactionFacade { _ in
            .conflict(.init(body: .json(problem)))
        }

        do {
            _ = try await facade.classifyBankTransaction(
                id: BankTransactionID(rawValue: "btx-stale"),
                reason: "irrelevant",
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
            code: "settlement.create_denied",
            detail: "Missing settlement.create",
            traceID: "trace-classify-1"
        )
        let facade = OpenAPIClassifyBankTransactionFacade { _ in
            .forbidden(.init(body: .json(problem)))
        }

        do {
            _ = try await facade.classifyBankTransaction(
                id: BankTransactionID(rawValue: "btx-1"),
                reason: "other",
                note: "fee",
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
