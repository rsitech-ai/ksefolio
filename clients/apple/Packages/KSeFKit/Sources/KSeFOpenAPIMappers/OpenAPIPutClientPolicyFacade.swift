import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the twentieth mutating write spike:
/// `PUT /v1/client-policy` (`putClientPolicy`).
///
/// Sibling of `OpenAPIUpdateClientPolicyFacade` (same body, PUT full-replace
/// semantics). Maps hand-written `ClientPolicyUpdateDTO` → generated request
/// body and generated `ClientPolicy` → `ClientPolicyDTO`; explicit `403` +
/// default problem → `APIError.problem`. Construct this type explicitly (or
/// wrap a generated `Client`). Apps and `KSeFAppSupport` do **not** link
/// `KSeFOpenAPIMappers`; hand-written `KSeFAPIClient.putClientPolicy`
/// remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.ClientPolicy.asDomain()`. Closed `aiPolicy`
/// enum rejects unknown wire values via
/// `OpenAPIMappingError.unsupportedClientPolicyAiPolicy`. Last remaining
/// safe mutating write on the spike (credential/auth manage + KSeF
/// connection manage held out).
///
/// ponytail: ceiling — twentieth write-op façade only (client-policy PUT;
/// body + closed aiPolicy + `200` ok / explicit `403`). credential/auth
/// manage / createKsefConnection / revokeKsefConnection + SSE still
/// hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + decide whether to
/// swap behind `KSeFAPIClient`.
package struct OpenAPIPutClientPolicyFacade: Sendable {
    package typealias PutClientPolicyOperation = @Sendable (
        Operations.PutClientPolicy.Input
    ) async throws -> Operations.PutClientPolicy.Output

    private let put: PutClientPolicyOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(put: @escaping PutClientPolicyOperation) {
        self.put = put
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.putClientPolicy($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.putClientPolicy(_:)`.
    package func putClientPolicy(
        _ update: ClientPolicyUpdateDTO
    ) async throws -> ClientPolicyDTO {
        let output = try await put(
            .init(body: .json(try Self.generatedUpdate(from: update)))
        )
        return try output.asClientPolicyDTO()
    }

    private static func generatedUpdate(
        from update: ClientPolicyUpdateDTO
    ) throws -> Components.Schemas.ClientPolicyUpdate {
        let aiPolicy: Components.Schemas.ClientPolicyUpdate.AiPolicyPayload?
        if let raw = update.aiPolicy {
            guard let mapped = Components.Schemas.ClientPolicyUpdate.AiPolicyPayload(
                rawValue: raw
            ) else {
                throw OpenAPIMappingError.unsupportedClientPolicyAiPolicy(raw)
            }
            aiPolicy = mapped
        } else {
            aiPolicy = nil
        }
        return .init(
            aiPolicy: aiPolicy,
            spotlightIndexingAllowed: update.spotlightIndexingAllowed,
            cacheRetentionDays: update.cacheRetentionDays,
            notificationPreviewAllowed: update.notificationPreviewAllowed,
            requireLocalAuthForSensitiveActions: update.requireLocalAuthForSensitiveActions
        )
    }
}

extension Operations.PutClientPolicy.Output {
    /// Maps a generated putClientPolicy output into the hand-written DTO.
    package func asClientPolicyDTO() throws -> ClientPolicyDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .forbidden(forbidden):
            throw APIError.problem(try forbidden.body.applicationProblemJson.asDomain())
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
