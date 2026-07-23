import Foundation
import Testing

import KSeFAPI
import KSeFDomain
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listSyncRuns output → same DTO as hand-written path.
///
/// `listDevices` is absent from the contract (register/update only); this is
/// the closest read-only list op that reuses an existing row mapper (`SyncRun`).
struct OpenAPIListSyncRunsFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let syncRunPageJSON = Data(
        """
        {
          "runs": [
            {
              "id": "run-1",
              "organizationID": "org-1",
              "status": "completed",
              "startedAt": "2026-07-01T12:00:00Z",
              "errorQuarantineCount": 0,
              "detail": {}
            }
          ],
          "nextCursor": "run-1"
        }
        """.utf8
    )

    @Test func syncRunPageGeneratedDecodeMapsToHandWritten() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.SyncRunPage.self,
            from: Self.syncRunPageJSON
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            SyncRunPageDTO.self,
            from: Self.syncRunPageJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.runs.count == 1)
        #expect(mapped.nextCursor == "run-1")
        #expect(mapped.runs[0].id == "run-1")
        #expect(mapped.runs[0].detail == .object([:]))
    }

    /// Null end-cursor (empty / past-end page) must decode on generated path
    /// and map to hand-written `String?` — contract already nullable (live server
    /// `Option`); locks sibling of bank/inbox `16f81aa`.
    @Test func syncRunPageNullEndCursorMapsToHandWritten() throws {
        let json = Data(
            """
            {
              "runs": [],
              "nextCursor": null
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.SyncRunPage.self,
            from: json
        )
        let mapped = try generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            SyncRunPageDTO.self,
            from: json
        )
        #expect(mapped == handwritten)
        #expect(mapped.runs.isEmpty)
        #expect(mapped.nextCursor == nil)
    }

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generatedPage = try decoder.decode(
            Components.Schemas.SyncRunPage.self,
            from: Self.syncRunPageJSON
        )
        let handwritten = try JSONDecoder().decode(
            SyncRunPageDTO.self,
            from: Self.syncRunPageJSON
        )

        let facade = OpenAPIListSyncRunsFacade { input in
            #expect(input.query.cursor == "cursor-1")
            #expect(input.query.limit == 20)
            return .ok(.init(body: .json(generatedPage)))
        }

        let page = try await facade.listSyncRuns(
            cursor: "cursor-1",
            limit: 20
        )
        #expect(page == handwritten)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "auth.forbidden",
            detail: "No dashboard.read",
            traceID: "trace-sync-1"
        )
        let facade = OpenAPIListSyncRunsFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listSyncRuns()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
