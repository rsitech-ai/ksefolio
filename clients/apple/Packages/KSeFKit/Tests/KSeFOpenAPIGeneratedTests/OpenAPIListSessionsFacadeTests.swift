import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listSessions output → same DTO as hand-written path.
///
/// Exercises `SessionList.asDomain()` / `DeviceSession.asDomain()` (dates →
/// ISO8601Format). Closest list op for device sessions (no `listDevices`).
struct OpenAPIListSessionsFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let sessionsJSON = Data(
        """
        {
          "sessions": [
            {
              "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "platform": "macos",
              "createdAt": "2026-07-01T12:00:00Z",
              "current": true
            },
            {
              "id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "platform": "ios",
              "createdAt": "2026-06-01T12:00:00Z",
              "revokedAt": "2026-06-15T12:00:00Z",
              "current": false
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.SessionList.self,
            from: Self.sessionsJSON
        )
        let handwritten = try JSONDecoder().decode(
            SessionListDTO.self,
            from: Self.sessionsJSON
        )

        let facade = OpenAPIListSessionsFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let list = try await facade.listSessions()
        #expect(list == handwritten)
        #expect(list.sessions.count == 2)
        #expect(list.sessions[0].current == true)
        #expect(list.sessions[0].platform == "macos")
        #expect(list.sessions[1].revokedAt == "2026-06-15T12:00:00Z")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-sessions-1"
        )
        let facade = OpenAPIListSessionsFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listSessions()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
