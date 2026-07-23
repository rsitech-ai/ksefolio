import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getMyLatestExport output → same DTO as hand-written path.
///
/// Exercises `OrganizationExport.asDomain()` (status/format rawValue; dates →
/// ISO8601Format).
struct OpenAPIGetMyLatestExportFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let exportJSON = Data(
        """
        {
          "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
          "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "requestedByUserID": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "jobID": "dddddddd-dddd-dddd-dddd-dddddddddddd",
          "status": "completed",
          "format": "json",
          "includeRaw": false,
          "invoiceCount": 3,
          "settlementCount": 1,
          "createdAt": "2026-07-01T12:00:00Z",
          "finishedAt": "2026-07-01T12:05:00Z",
          "expiresAt": "2026-07-08T12:05:00Z",
          "byteLength": 1024,
          "contentType": "application/json",
          "sha256": "abc123",
          "downloadPath": "/v1/exports/download/tok-1"
        }
        """.utf8
    )

    @Test func facadeStubCallSiteMapsToSameDTO() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.OrganizationExport.self,
            from: Self.exportJSON
        )
        let handwritten = try JSONDecoder().decode(
            OrganizationExportDTO.self,
            from: Self.exportJSON
        )

        let facade = OpenAPIGetMyLatestExportFacade { _ in
            .ok(.init(body: .json(generated)))
        }

        let export = try await facade.myLatestExport()
        #expect(export == handwritten)
        #expect(export.status == "completed")
        #expect(export.format == "json")
        #expect(export.downloadPath == "/v1/exports/download/tok-1")
    }

    @Test func facadeMapsNotFoundOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "export.not_found",
            detail: "No export requested yet",
            traceID: "trace-export-404"
        )
        let facade = OpenAPIGetMyLatestExportFacade { _ in
            .notFound(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.myLatestExport()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "No export requested yet")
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
            traceID: "trace-export-1"
        )
        let facade = OpenAPIGetMyLatestExportFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.myLatestExport()
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
