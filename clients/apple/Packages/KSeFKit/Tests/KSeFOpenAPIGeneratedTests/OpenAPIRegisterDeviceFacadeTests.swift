import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: first mutating write — registerDevice request→response + problem.
///
/// Hand-written `KSeFAPIClient.registerDevice` stays shipping default; apps
/// unlinked. Write path started, not cutover.
struct OpenAPIRegisterDeviceFacadeTests {
    private static let deviceJSON = Data(
        """
        {
          "id": "dev-1",
          "platform": "ios"
        }
        """.utf8
    )

    @Test func deviceGeneratedDecodeMapsToHandWritten() throws {
        let generated = try JSONDecoder().decode(
            Components.Schemas.Device.self,
            from: Self.deviceJSON
        )
        let mapped = generated.asDomain()
        let handwritten = try JSONDecoder().decode(
            DeviceDTO.self,
            from: Self.deviceJSON
        )
        #expect(mapped == handwritten)
        #expect(mapped.id == "dev-1")
        #expect(mapped.platform == "ios")
        #expect(mapped.createdAt == nil)
    }

    @Test func facadeStubMapsRequestBodyAndCreatedResponse() async throws {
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
            pushToken: "push-tok",
            appVersion: "1.0.0",
            osVersion: "26.0",
            capabilities: ["push"]
        )

        let facade = OpenAPIRegisterDeviceFacade { input in
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.platform == .ios)
            #expect(body.pushToken == "push-tok")
            #expect(body.appVersion == "1.0.0")
            #expect(body.osVersion == "26.0")
            #expect(body.capabilities == ["push"])
            return .created(.init(body: .json(generated)))
        }

        let device = try await facade.registerDevice(registration)
        #expect(device == handwritten)
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/unauthorized",
            title: "Unauthorized",
            status: 401,
            code: "auth.unauthorized",
            detail: "Missing bearer",
            traceID: "trace-reg-1"
        )
        let facade = OpenAPIRegisterDeviceFacade { _ in
            .default(
                statusCode: 401,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.registerDevice(
                DeviceRegistrationDTO(platform: "ios", pushToken: "tok")
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 401)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func facadeRejectsUnknownPlatformOnClosedEnum() async throws {
        let facade = OpenAPIRegisterDeviceFacade { _ in
            Issue.record("should not call operation")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedDevicePlatform("android")) {
            _ = try await facade.registerDevice(
                DeviceRegistrationDTO(platform: "android", pushToken: "tok")
            )
        }
    }
}
