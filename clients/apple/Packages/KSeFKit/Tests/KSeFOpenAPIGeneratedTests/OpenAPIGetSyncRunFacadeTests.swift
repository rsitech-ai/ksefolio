import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getSyncRun output → same DTO as hand-written path.
///
/// Reuses `SyncRun.asDomain()` (same row mapper as `OpenAPIListSyncRunsFacade`).
struct OpenAPIGetSyncRunFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let syncRunJSON = Data(
        """
        {
          "id": "run-1",
          "organizationID": "org-1",
          "status": "completed",
          "startedAt": "2026-07-01T12:00:00Z",
          "errorQuarantineCount": 0,
          "detail": {}
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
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

        let facade = OpenAPIGetSyncRunFacade { input in
            #expect(input.path.syncRunID == "run-1")
            return .ok(.init(body: .json(generated)))
        }

        let run = try await facade.syncRun(id: "run-1")
        #expect(run == handwritten)
        #expect(run.status == "completed")
        #expect(run.detail == .object([:]))
        #expect(run.finishedAt == nil)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "sync.not_found",
            detail: "Unknown sync run or wrong organization",
            traceID: "trace-sync-get-1"
        )
        let facade = OpenAPIGetSyncRunFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.syncRun(id: "missing")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "Unknown sync run or wrong organization")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
