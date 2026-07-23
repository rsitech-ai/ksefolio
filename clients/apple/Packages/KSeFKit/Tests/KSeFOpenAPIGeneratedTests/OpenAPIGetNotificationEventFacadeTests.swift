import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getNotificationEvent output → same DTO as hand-written path.
struct OpenAPIGetNotificationEventFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    /// Empty detail: generated required object ↔ DTO `JSONValue.object([:])`.
    private static let notificationEventJSON = Data(
        """
        {
          "id": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "category": "sync.completed",
          "routeToken": "evt:cccccccc-cccc-cccc-cccc-cccccccccccc",
          "createdAt": "2026-07-01T12:00:00Z",
          "detail": {}
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.NotificationEvent.self,
            from: Self.notificationEventJSON
        )
        let handwritten = try JSONDecoder().decode(
            NotificationEventDTO.self,
            from: Self.notificationEventJSON
        )

        let facade = OpenAPIGetNotificationEventFacade { input in
            #expect(input.path.eventID == "cccccccc-cccc-cccc-cccc-cccccccccccc")
            return .ok(.init(body: .json(generated)))
        }

        let event = try await facade.notificationEvent(
            id: "cccccccc-cccc-cccc-cccc-cccccccccccc"
        )
        #expect(event == handwritten)
        #expect(event.category == "sync.completed")
        #expect(event.routeToken == "evt:cccccccc-cccc-cccc-cccc-cccccccccccc")
        #expect(event.detail == .object([:]))
    }

    @Test func facadeMapsNotFoundOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "notification.not_found",
            detail: "Unknown event or wrong organization",
            traceID: "trace-notif-404"
        )
        let facade = OpenAPIGetNotificationEventFacade { _ in
            .notFound(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.notificationEvent(id: "missing")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "Unknown event or wrong organization")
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
            traceID: "trace-notif-1"
        )
        let facade = OpenAPIGetNotificationEventFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.notificationEvent(id: "cccccccc-cccc-cccc-cccc-cccccccccccc")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
