import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: second mutating write — updateDevice request→response + problem.
///
/// Hand-written `KSeFAPIClient.updateDevice` stays shipping default; apps
/// unlinked. Write path extended, not cutover.
struct OpenAPIUpdateDeviceFacadeTests {
    private static let deviceJSON = Data(
        """
        {
          "id": "dev-1",
          "platform": "ios"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyAndOkResponse() async throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Device.self,
            from: Self.deviceJSON
        )
        let handwritten = try JSONDecoder().decode(
            DeviceDTO.self,
            from: Self.deviceJSON
        )

        let registration = DeviceRegistrationDTO(
            platform: "ios",
            pushToken: "push-tok-2",
            appVersion: "1.0.1",
            osVersion: "26.1",
            capabilities: ["push"]
        )

        let facade = OpenAPIUpdateDeviceFacade { input in
            #expect(input.path.deviceID == "dev-1")
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.platform == .ios)
            #expect(body.pushToken == "push-tok-2")
            #expect(body.appVersion == "1.0.1")
            #expect(body.osVersion == "26.1")
            #expect(body.capabilities == ["push"])
            return .ok(.init(body: .json(generated)))
        }

        let device = try await facade.updateDevice(
            id: "dev-1",
            registration: registration
        )
        #expect(device == handwritten)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/not-found",
            title: "Not Found",
            status: 404,
            code: "device.not_found",
            detail: "Unknown device",
            traceID: "trace-upd-1"
        )
        let facade = OpenAPIUpdateDeviceFacade { _ in
            .default(
                statusCode: 404,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.updateDevice(
                id: "missing",
                registration: DeviceRegistrationDTO(platform: "ios", pushToken: "tok")
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 404)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeRejectsUnknownPlatformOnClosedEnum() async throws {
        let facade = OpenAPIUpdateDeviceFacade { _ in
            Issue.record("should not call operation")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedDevicePlatform("android")) {
            _ = try await facade.updateDevice(
                id: "dev-1",
                registration: DeviceRegistrationDTO(platform: "android", pushToken: "tok")
            )
        }
    }
}
