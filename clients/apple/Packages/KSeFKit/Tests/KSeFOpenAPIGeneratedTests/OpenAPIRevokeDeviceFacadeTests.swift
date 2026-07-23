import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: third mutating write — revokeDevice (delete device) path +
/// problem. Closest remaining delete/revoke after updateDevice.
///
/// Hand-written `KSeFAPI` stays shipping default; apps unlinked. Write path
/// extended, not cutover.
struct OpenAPIRevokeDeviceFacadeTests {
    @Test func facadeStubMapsPathAndNoContent() async throws {
        let facade = OpenAPIRevokeDeviceFacade { input in
            #expect(input.path.deviceID == "dev-1")
            return .noContent
        }

        try await facade.revokeDevice(id: "dev-1")
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "device.not_found",
            detail: "Unknown device",
            traceID: "trace-rev-1"
        )
        let facade = OpenAPIRevokeDeviceFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            try await facade.revokeDevice(id: "missing")
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
