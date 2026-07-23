import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated getOrganizationExport output → same DTO as
/// hand-written path.
///
/// Exercises `OrganizationExport.asDomain()` (status/format rawValue; dates →
/// ISO8601Format). No explicit `404` in the contract — unknown id arrives as
/// default problem.
struct OpenAPIGetOrganizationExportFacadeTests {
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

        let facade = OpenAPIGetOrganizationExportFacade { input in
            #expect(input.path.organizationID == "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
            #expect(input.path.exportID == "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
            return .ok(.init(body: .json(generated)))
        }

        let export = try await facade.organizationExport(
            organizationID: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
            exportID: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        )
        #expect(export == handwritten)
        #expect(export.status == "completed")
        #expect(export.format == "json")
        #expect(export.downloadPath == "/v1/exports/download/tok-1")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "export.not_found",
            detail: "Unknown export or wrong organization",
            traceID: "trace-org-export-1"
        )
        let facade = OpenAPIGetOrganizationExportFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.organizationExport(
                organizationID: "org-missing",
                exportID: "export-missing"
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "Unknown export or wrong organization")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
