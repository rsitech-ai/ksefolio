import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: fifteenth mutating write — enqueueSyncRun (org-scoped
/// ksef.sync enqueue) idempotency + accepted / problem.
///
/// Sibling of listSyncRuns / getSyncRun on the generated path. Hand-written
/// `KSeFAPIClient.enqueueSyncRun` stays shipping default; apps unlinked.
/// Write path extended, not cutover.
struct OpenAPIEnqueueSyncRunFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    /// Queued enqueue shape: status queued, empty detail, no finishedAt.
    private static let syncRunJSON = Data(
        """
        {
          "id": "run-enqueue-1",
          "organizationID": "org-1",
          "status": "queued",
          "startedAt": "2026-07-02T10:00:00Z",
          "errorQuarantineCount": 0,
          "detail": {}
        }
        """.utf8
    )

    @Test func facadeStubMapsIdempotencyAndAcceptedResponse() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.SyncRun.self,
            from: Self.syncRunJSON
        )
        let handwritten = try JSONDecoder().decode(
            SyncRunDTO.self,
            from: Self.syncRunJSON
        )
        let key = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!

        let facade = OpenAPIEnqueueSyncRunFacade { input in
            #expect(input.headers.idempotencyKey == key.uuidString)
            return .accepted(.init(body: .json(generated)))
        }

        let run = try await facade.enqueueSyncRun(idempotencyKey: key)
        #expect(run == handwritten)
        #expect(run.id == "run-enqueue-1")
        #expect(run.status == "queued")
        #expect(run.detail == .object([:]))
        #expect(run.finishedAt == nil)
        #expect(run.startedAt == "2026-07-02T10:00:00Z")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "organization.manage_denied",
            detail: "Missing organization.manage",
            traceID: "trace-enqueue-sync-1"
        )
        let facade = OpenAPIEnqueueSyncRunFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.enqueueSyncRun()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.code == "organization.manage_denied")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
