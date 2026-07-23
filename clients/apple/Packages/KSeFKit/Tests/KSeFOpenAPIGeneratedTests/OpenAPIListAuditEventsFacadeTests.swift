import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listAuditEvents output → same DTO as hand-written path.
///
/// Ops-facing audit trail (`audit.read`). Reuses existing row mapper
/// (`AuditEvent`); page mapper + explicit 403 problem branch.
struct OpenAPIListAuditEventsFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let auditEventPageJSON = Data(
        """
        {
          "events": [
            {
              "sequence": "42",
              "occurredAt": "2026-07-01T12:00:00Z",
              "action": "job.requeue",
              "resourceType": "job",
              "resourceID": "job-1",
              "detail": {}
            }
          ],
          "nextCursor": "42"
        }
        """.utf8
    )

    @Test func auditEventPageGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.AuditEventPage.self,
            from: Self.auditEventPageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            AuditEventPageDTO.self,
            from: Self.auditEventPageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.events.count == 1)
        #expect(mapped.nextCursor == "42")
        #expect(mapped.events[0].sequence == "42")
        #expect(mapped.events[0].detail == .object([:]))
    }

    /// Null end-cursor (empty / past-end page) must decode on generated path
    /// and map to hand-written `String?` — contract already nullable (live server
    /// `Option`); locks sibling of bank/inbox `16f81aa`.
    @Test func auditEventPageNullEndCursorMapsToHandWritten() throws {
        let json = Data(
            """
            {
              "events": [],
              "nextCursor": null
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.AuditEventPage.self,
            from: json
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            AuditEventPageDTO.self,
            from: json
        )
        #expect(mapped == handwritten)
        #expect(mapped.events.isEmpty)
        #expect(mapped.nextCursor == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generatedPage = try decoder.decode(
            Components.Schemas.AuditEventPage.self,
            from: Self.auditEventPageJSON
        )
        let handwritten = try JSONDecoder().decode(
            AuditEventPageDTO.self,
            from: Self.auditEventPageJSON
        )

        let facade = OpenAPIListAuditEventsFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 50)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.listAuditEvents(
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
            detail: "No audit.read",
            traceID: "trace-audit-403"
        )
        let facade = OpenAPIListAuditEventsFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.listAuditEvents()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "No audit.read")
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
            traceID: "trace-audit-1"
        )
        let facade = OpenAPIListAuditEventsFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listAuditEvents()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
