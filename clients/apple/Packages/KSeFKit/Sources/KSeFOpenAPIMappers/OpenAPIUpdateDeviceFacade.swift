import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the second mutating write spike:
/// `PATCH /v1/devices/{deviceID}` (`updateDevice`).
///
/// Maps hand-written `DeviceRegistrationDTO` → generated request body and
/// generated `Device` → `DeviceDTO`. Construct this type explicitly (or wrap
/// a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.updateDevice` remains
/// the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.Device.asDomain()`. Maps default problem bodies
/// to `APIError.problem`. Closed `platform` enum rejects unknown wire values
/// via `OpenAPIMappingError.unsupportedDevicePlatform` (same ceiling as
/// `registerDevice`).
///
/// ponytail: ceiling — second write-op façade; follow-ons are
/// `OpenAPIRevokeDeviceFacade` / `OpenAPIRejectSuggestionFacade` /
/// `OpenAPIConfirmSuggestionFacade` / `OpenAPICreateManualSettlementFacade`.
/// revokeSession / other mutating writes + SSE still hand-written.
/// `OpenAPIAuthMiddleware` sketch exists but no live URLSession call parity;
/// inject a stub or a preconfigured `Client` when experimenting. Upgrade:
/// token-provider middleware + more write ops, then decide whether to swap
/// behind `KSeFAPIClient`.
package struct OpenAPIUpdateDeviceFacade: Sendable {
    package typealias UpdateDeviceOperation = @Sendable (
        Operations.UpdateDevice.Input
    ) async throws -> Operations.UpdateDevice.Output

    private let update: UpdateDeviceOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(update: @escaping UpdateDeviceOperation) {
        self.update = update
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.updateDevice($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.updateDevice(id:registration:)`.
    package func updateDevice(
        id: String,
        registration: DeviceRegistrationDTO
    ) async throws -> DeviceDTO {
        let output = try await update(
            .init(
                path: .init(deviceID: id),
                body: .json(try Self.generatedRegistration(from: registration))
            )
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

extension Operations.UpdateDevice.Output {
    /// Maps a generated updateDevice output into the hand-written DTO.
    package func asDeviceDTO() throws -> DeviceDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
