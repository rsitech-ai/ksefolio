import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: sixteenth mutating write — revokeSession (remote session
/// revoke) path + problem. Sibling of listSessions / revokeDevice.
///
/// Hand-written `KSeFAPI` stays shipping default; apps unlinked. Write path
/// extended, not cutover.
struct OpenAPIRevokeSessionFacadeTests {
    @Test func facadeStubMapsPathAndNoContent() async throws {
        let facade = OpenAPIRevokeSessionFacade { input in
            #expect(input.path.sessionID == "sess-1")
            return .noContent
        }

        try await facade.revokeSession(id: "sess-1")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "session.not_found",
            detail: "Unknown session",
            traceID: "trace-sess-rev-1"
        )
        let facade = OpenAPIRevokeSessionFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            try await facade.revokeSession(id: "missing")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.code == "session.not_found")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
