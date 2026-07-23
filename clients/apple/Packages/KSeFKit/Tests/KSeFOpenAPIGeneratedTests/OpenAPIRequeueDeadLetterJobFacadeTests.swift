import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: nineteenth mutating write — requeueDeadLetterJob (ops-facing
/// dead-letter requeue) path + idempotency + problem / not-found.
///
/// Preferred sibling of listDeadLetterJobs. Hand-written
/// `KSeFAPIClient.requeueDeadLetterJob` stays shipping default; apps unlinked.
/// Write path extended, not cutover. Last remaining safe mutating write on
/// the spike (credential/auth / KSeF connection manage held out; twentieth
/// write is `putClientPolicy`).
struct OpenAPIRequeueDeadLetterJobFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let requeuedJobJSON = Data(
        """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "kind": "reconcile_org",
          "payload": {"organizationId": "org-1"},
          "attempt": 0,
          "state": "pending",
          "createdAt": "2026-07-20T10:00:00Z",
          "updatedAt": "2026-07-21T12:00:00Z"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathIdempotencyAndOkResponse() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.RequeuedJob.self,
            from: Self.requeuedJobJSON
        )
        let handwritten = try JSONDecoder().decode(
            RequeuedJobDTO.self,
            from: Self.requeuedJobJSON
        )
        let key = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let jobID = "11111111-1111-1111-1111-111111111111"

        let facade = OpenAPIRequeueDeadLetterJobFacade { input in
            #expect(input.path.jobID == jobID)
            #expect(input.headers.idempotencyKey == key.uuidString)
            return .ok(.init(body: .json(generated)))
        }

        let result = try await facade.requeueDeadLetterJob(
            id: jobID,
            idempotencyKey: key
        )
        #expect(result == handwritten)
        #expect(result.state == "pending")
        #expect(result.attempt == 0)
        #expect(result.payload == .object(["organizationId": .string("org-1")]))
    }

    @Test func facadeMapsNotFoundToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "about:blank",
            title: "Not Found",
            status: 404,
            code: "job.not_found",
            detail: "Job not found, not dead-lettered, or wrong organization",
            traceID: "trace-requeue-404"
        )
        let facade = OpenAPIRequeueDeadLetterJobFacade { _ in
            .notFound(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.requeueDeadLetterJob(id: "missing-job")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.code == "job.not_found")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsForbiddenToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "jobs.dead_letters_denied",
            detail: "Missing jobs.dead_letters",
            traceID: "trace-requeue-403"
        )
        let facade = OpenAPIRequeueDeadLetterJobFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.requeueDeadLetterJob(id: "job-1")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.detail == "Missing jobs.dead_letters")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
