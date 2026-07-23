import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the first mutating write spike:
/// `POST /v1/devices` (`registerDevice`).
///
/// Maps hand-written `DeviceRegistrationDTO` → generated request body and
/// generated `Device` → `DeviceDTO`. Construct this type explicitly (or wrap
/// a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.registerDevice` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.Device.asDomain()`. Maps default problem bodies
/// to `APIError.problem`. Closed `platform` enum rejects unknown wire values
/// via `OpenAPIMappingError.unsupportedDevicePlatform` (same ceiling as
/// invoice direction on list queries).
///
/// ponytail: ceiling — first write-op façade; follow-ons are
/// `OpenAPIUpdateDeviceFacade` / `OpenAPIRevokeDeviceFacade`. revokeSession /
/// other mutating writes + SSE still hand-written. `OpenAPIAuthMiddleware`
/// sketch exists but no live URLSession call parity; inject a stub or a
/// preconfigured `Client` when experimenting. Upgrade: token-provider
/// middleware + more write ops, then decide whether to swap behind
/// `KSeFAPIClient`.
package struct OpenAPIRegisterDeviceFacade: Sendable {
    package typealias RegisterDeviceOperation = @Sendable (
        Operations.RegisterDevice.Input
    ) async throws -> Operations.RegisterDevice.Output

    private let register: RegisterDeviceOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(register: @escaping RegisterDeviceOperation) {
        self.register = register
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.registerDevice($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.registerDevice(_:)`.
    package func registerDevice(_ registration: DeviceRegistrationDTO) async throws -> DeviceDTO {
        let output = try await register(
            .init(body: .json(try Self.generatedRegistration(from: registration)))
        )
        return try output.asDeviceDTO()
    }

    private static func generatedRegistration(
        from registration: DeviceRegistrationDTO
    ) throws -> Components.Schemas.DeviceRegistration {
        guard let platform = Components.Schemas.DeviceRegistration.PlatformPayload(
            rawValue: registration.platform
        ) else {
            throw OpenAPIMappingError.unsupportedDevicePlatform(registration.platform)
        }
        return .init(
            platform: platform,
            pushToken: registration.pushToken,
            appVersion: registration.appVersion,
            osVersion: registration.osVersion,
            capabilities: registration.capabilities
        )
    }
}

extension Operations.RegisterDevice.Output {
    /// Maps a generated registerDevice output into the hand-written DTO.
    package func asDeviceDTO() throws -> DeviceDTO {
        switch self {
        case let .created(created):
            return try created.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
