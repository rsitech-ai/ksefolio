import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated listKsefConnections output → same DTO as hand-written path.
struct OpenAPIListKsefConnectionsFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let ksefConnectionsJSON = Data(
        """
        {
          "connections": [
            {
              "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
              "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "certificateSerial": "ABC123",
              "certificateFingerprint": "aa:bb:cc",
              "subject": "CN=Test",
              "validFrom": "2026-01-01T00:00:00Z",
              "validUntil": "2027-01-01T00:00:00Z",
              "providerKind": "memory_test",
              "providerKeyReference": "mem:key-1",
              "status": "active",
              "createdAt": "2026-07-01T12:00:00Z"
            },
            {
              "id": "cccccccc-cccc-cccc-cccc-cccccccccccc",
              "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
              "certificateSerial": "DEF456",
              "certificateFingerprint": "dd:ee:ff",
              "subject": "CN=Rotated",
              "validFrom": "2026-02-01T00:00:00Z",
              "validUntil": "2027-02-01T00:00:00Z",
              "providerKind": "memory_test",
              "providerKeyReference": "mem:key-2",
              "status": "revoked",
              "createdAt": "2026-07-02T12:00:00Z",
              "rotatedAt": "2026-07-03T12:00:00Z",
              "revokedAt": "2026-07-04T12:00:00Z"
            }
          ]
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.KsefConnectionList.self,
            from: Self.ksefConnectionsJSON
        )
        let handwritten = try JSONDecoder().decode(
            KsefConnectionListDTO.self,
            from: Self.ksefConnectionsJSON
        )

        let facade = OpenAPIListKsefConnectionsFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let list = try await facade.listKsefConnections()
        #expect(list == handwritten)
        #expect(list.connections.count == 2)
        #expect(list.connections[0].status == "active")
        #expect(list.connections[1].revokedAt == "2026-07-04T12:00:00Z")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-ksef-conn-1"
        )
        let facade = OpenAPIListKsefConnectionsFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.listKsefConnections()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
