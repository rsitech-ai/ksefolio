import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: fifth mutating write — confirmSuggestion (recon confirm)
/// path + body (optional partial amount) + idempotency + problem / conflict.
///
/// Second financial recon write on the generated path. Hand-written
/// `KSeFAPIClient.confirmSuggestion` stays shipping default; apps unlinked.
/// Write path extended, not cutover.
struct OpenAPIConfirmSuggestionFacadeTests {
    private static let confirmedJSON = Data(
        """
        {
          "suggestionID": "sug-1",
          "status": "confirmed",
          "resourceVersion": "3"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyHeadersAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.ReconciliationReviewResult.self,
            from: Self.confirmedJSON
        )
        let handwritten = try JSONDecoder().decode(
            ReconciliationReviewResultDTO.self,
            from: Self.confirmedJSON
        )
        let key = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let amount = try #require(Money(rawAmount: "40.00", currency: .pln))

        let facade = OpenAPIConfirmSuggestionFacade { input in
            #expect(input.path.suggestionID == "sug-1")
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.expectedResourceVersion == "2")
            #expect(body.reason == "partial")
            #expect(body.amount?.value1.amount == "40.00")
            #expect(body.amount?.value1.currency == "PLN")
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.confirmSuggestion(
            id: SuggestionID(rawValue: "sug-1"),
            expectedResourceVersion: "2",
            reason: "partial",
            amount: amount,
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.status == .confirmed)
        #expect(result.resourceVersion == "3")
    }

    @Test func facadeMapsConflictToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "RESOURCE_VERSION_CONFLICT",
            status: 409,
            code: "RESOURCE_VERSION_CONFLICT",
            detail: "Resource version conflict",
            traceID: "trace-conf-conflict"
        )
        let facade = OpenAPIConfirmSuggestionFacade { _ in
            .conflict(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.confirmSuggestion(
                id: SuggestionID(rawValue: "sug-stale"),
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
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "suggestion.not_found",
            detail: "Unknown suggestion",
            traceID: "trace-conf-1"
        )
        let facade = OpenAPIConfirmSuggestionFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.confirmSuggestion(
                id: SuggestionID(rawValue: "missing"),
                expectedResourceVersion: "1"
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
