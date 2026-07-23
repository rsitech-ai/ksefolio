import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listDeadLetterJobs output → same DTO as hand-written path.
///
/// Ops-facing dead-letter list (`jobs.dead_letters`). Reuses existing row mapper
/// (`DeadLetterJob`); page mapper + explicit 403 problem branch.
struct OpenAPIListDeadLetterJobsFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let deadLetterJobPageJSON = Data(
        """
        {
          "jobs": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "kind": "reconcile_org",
              "payload": {"organizationId": "org-1"},
              "attempt": 8,
              "lastError": "handler failed: missing field",
              "createdAt": "2026-07-20T10:00:00Z",
              "updatedAt": "2026-07-21T11:00:00Z"
            }
          ],
          "nextCursor": "11111111-1111-1111-1111-111111111111"
        }
        """.utf8
    )

    @Test func deadLetterJobPageGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.DeadLetterJobPage.self,
            from: Self.deadLetterJobPageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            DeadLetterJobPageDTO.self,
            from: Self.deadLetterJobPageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.jobs.count == 1)
        #expect(mapped.nextCursor == "11111111-1111-1111-1111-111111111111")
        #expect(mapped.jobs[0].kind == "reconcile_org")
        #expect(mapped.jobs[0].payload == .object(["organizationId": .string("org-1")]))
    }

    /// Null end-cursor (empty / past-end page) must decode on generated path
    /// and map to hand-written `String?` — contract already nullable (live server
    /// `Option`); locks sibling of bank/inbox `16f81aa`.
    @Test func deadLetterJobPageNullEndCursorMapsToHandWritten() throws {
        let json = Data(
            """
            {
              "jobs": [],
              "nextCursor": null
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.DeadLetterJobPage.self,
            from: json
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            DeadLetterJobPageDTO.self,
            from: json
        )
        #expect(mapped == handwritten)
        #expect(mapped.jobs.isEmpty)
        #expect(mapped.nextCursor == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generatedPage = try decoder.decode(
            Components.Schemas.DeadLetterJobPage.self,
            from: Self.deadLetterJobPageJSON
        )
        let handwritten = try JSONDecoder().decode(
            DeadLetterJobPageDTO.self,
            from: Self.deadLetterJobPageJSON
        )

        let facade = OpenAPIListDeadLetterJobsFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 50)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.listDeadLetters(
            cursor: "cursor-1",
            limit: 50
        )
        #expect(page == handwritten)
    }

    @Test func facadeMapsForbiddenOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No jobs.dead_letters",
            traceID: "trace-dl-403"
        )
        let facade = OpenAPIListDeadLetterJobsFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.listDeadLetters()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "No jobs.dead_letters")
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
            traceID: "trace-dl-1"
        )
        let facade = OpenAPIListDeadLetterJobsFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listDeadLetters()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
