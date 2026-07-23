import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: twelfth mutating write — createOrganizationExport (org
/// privacy export enqueue) path + body + closed format + idempotency +
/// accepted / forbidden / problem.
///
/// Sibling of getOrganizationExport / getMyLatestExport on the generated
/// path. Hand-written `KSeFAPIClient.createOrganizationExport` stays
/// shipping default; apps unlinked. Write path extended, not cutover.
struct OpenAPICreateOrganizationExportFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let exportJSON = Data(
        """
        {
          "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
          "organizationID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "requestedByUserID": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "jobID": "dddddddd-dddd-dddd-dddd-dddddddddddd",
          "status": "queued",
          "format": "json",
          "includeRaw": false,
          "invoiceCount": 0,
          "settlementCount": 0,
          "createdAt": "2026-07-01T12:00:00Z"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyHeadersAndAcceptedResponse() async throws {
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
        let key = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!

        let facade = OpenAPICreateOrganizationExportFacade { input in
            #expect(input.path.organizationID == "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
            #expect(input.headers.idempotencyKey == key.uuidString)
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.format == .json)
            #expect(body.includeRaw == false)
            return .accepted(.init(body: .json(generated)))
        }

        let export = try await facade.createOrganizationExport(
            organizationID: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
            request: OrganizationExportRequestDTO(format: "json", includeRaw: false),
            idempotencyKey: key
        )
        #expect(export == handwritten)
        #expect(export.status == "queued")
        #expect(export.format == "json")
        #expect(export.organizationID == "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
    }

    @Test func facadeRejectsUnsupportedFormat() async throws {
        let facade = OpenAPICreateOrganizationExportFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedOrganizationExportFormat("csv")) {
            _ = try await facade.createOrganizationExport(
                organizationID: "org-1",
                request: OrganizationExportRequestDTO(format: "csv")
            )
        }
    }

    @Test func facadeMapsForbiddenToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "invoice.export_raw_denied",
            detail: "Missing invoice.export_raw for includeRaw",
            traceID: "trace-export-forbidden"
        )
        let facade = OpenAPICreateOrganizationExportFacade { _ in
            .forbidden(.init(body: .applicationProblemJson(problem)))
        }

        do {
            _ = try await facade.createOrganizationExport(
                organizationID: "org-1",
                request: OrganizationExportRequestDTO(format: "zip", includeRaw: true)
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.code == "invoice.export_raw_denied")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.required",
            detail: "Missing bearer token",
            traceID: "trace-export-create-1"
        )
        let facade = OpenAPICreateOrganizationExportFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.createOrganizationExport(
                organizationID: "org-1",
                request: OrganizationExportRequestDTO()
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
