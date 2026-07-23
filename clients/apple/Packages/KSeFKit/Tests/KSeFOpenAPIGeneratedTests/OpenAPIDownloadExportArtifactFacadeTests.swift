import Foundation
import OpenAPIRuntime
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: generated downloadExportArtifact output → same
/// `(Data, filename?)` as hand-written `downloadExportArtifact`.
///
/// Parses optional `Content-Disposition` on Ok (live server always sends it).
/// Default problem only (no explicit `403` / `404` in the contract).
struct OpenAPIDownloadExportArtifactFacadeTests {
    private static let jsonBytes = Data(#"{"invoices":[],"settlements":[]}"#.utf8)
    private static let zipBytes = Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00])

    @Test func facadeStubZipBodyMapsDispositionFilename() async throws {
        let facade = OpenAPIDownloadExportArtifactFacade { input in
            #expect(input.path.downloadToken == "tok-1")
            return .ok(
                .init(
                    headers: .init(
                        contentDisposition: "attachment; filename=\"export-1.zip\""
                    ),
                    body: .applicationZip(HTTPBody(Self.zipBytes))
                )
            )
        }

        let artifact = try await facade.downloadExportArtifact(downloadToken: "tok-1")
        #expect(artifact.data == Self.zipBytes)
        #expect(artifact.filename == "export-1.zip")
    }

    @Test func facadeStubJsonBodyMapsWithoutFilename() async throws {
        let json = String(decoding: Self.jsonBytes, as: UTF8.self)
        let facade = OpenAPIDownloadExportArtifactFacade { input in
            #expect(input.path.downloadToken == "tok-2")
            return .ok(.init(body: .json(json)))
        }

        let artifact = try await facade.downloadExportArtifact(downloadToken: "tok-2")
        #expect(artifact.data == Self.jsonBytes)
        #expect(artifact.filename == nil)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "export.not_found",
            detail: "Unknown or expired download token",
            traceID: "trace-export-dl-1"
        )
        let facade = OpenAPIDownloadExportArtifactFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.downloadExportArtifact(downloadToken: "missing")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
            #expect(details.detail == "Unknown or expired download token")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
