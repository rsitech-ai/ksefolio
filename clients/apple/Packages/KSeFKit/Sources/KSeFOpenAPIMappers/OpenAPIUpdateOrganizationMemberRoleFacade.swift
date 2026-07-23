import Foundation

import KSeFAPI
import KSeFOpenAPIGenerated

/// Opt-in generated-client façade for the fourteenth mutating write spike:
/// `PUT /v1/organizations/{organizationID}/members/{userID}`
/// (`updateOrganizationMemberRole`).
///
/// Sibling of `OpenAPIListOrganizationMembersFacade` on the write path
/// (change a member role; requires `organization.manage`). Maps path
/// `organizationID` + `userID` + closed `role` → `OrganizationMemberDTO`;
/// `200 ok` + default problem → `APIError.problem`. Construct this type
/// explicitly (or wrap a generated `Client`). Apps and `KSeFAppSupport` do
/// **not** link `KSeFOpenAPIMappers`; hand-written
/// `KSeFAPIClient.updateOrganizationMemberRole` remains the shipping default.
///
/// Access is `package` because generated `Client` / `Operations` are package-
/// scoped (generator config). Same-package tests and future kit targets can
/// opt in; external apps still cannot silently switch.
///
/// Reuses `Components.Schemas.OrganizationMember.asDomain()`. Closed request
/// `role` enum rejects unknown wire values via
/// `OpenAPIMappingError.unsupportedOrganizationMemberRole`. Generated input
/// has no `Idempotency-Key` header; call-site matches
/// `KSeFAPIClient.updateOrganizationMemberRole(organizationID:userID:role:)`.
///
/// ponytail: ceiling — fourteenth write-op façade only (org member role PUT;
/// path + closed role + `200` ok / default problem). Fifteenth write is
/// `OpenAPIEnqueueSyncRunFacade`. revokeSession / putClientPolicy /
/// createKsefConnection / revokeKsefConnection / other mutating writes + SSE
/// still hand-written. `OpenAPIAuthMiddleware` sketch exists but no live
/// URLSession call parity; inject a stub or a preconfigured `Client` when
/// experimenting. Upgrade: token-provider middleware + more write ops, then
/// decide whether to swap behind `KSeFAPIClient`.
package struct OpenAPIUpdateOrganizationMemberRoleFacade: Sendable {
    package typealias UpdateOrganizationMemberRoleOperation = @Sendable (
        Operations.UpdateOrganizationMemberRole.Input
    ) async throws -> Operations.UpdateOrganizationMemberRole.Output

    private let update: UpdateOrganizationMemberRoleOperation

    /// Test / spike injection: supply a stub or transport-backed operation.
    package init(update: @escaping UpdateOrganizationMemberRoleOperation) {
        self.update = update
    }

    /// Wrap a generated OpenAPI `Client` (caller owns transport + middleware).
    package init(client: Client) {
        self.init { try await client.updateOrganizationMemberRole($0) }
    }

    /// Same call-site shape as `KSeFAPIClient.updateOrganizationMemberRole`.
    package func updateOrganizationMemberRole(
        organizationID: String,
        userID: String,
        role: String
    ) async throws -> OrganizationMemberDTO {
        let output = try await update(
            .init(
                path: .init(organizationID: organizationID, userID: userID),
                body: .json(try Self.generatedRoleUpdate(from: role))
            )
        )
        return try output.asOrganizationMemberDTO()
    }

    private static func generatedRoleUpdate(
        from role: String
    ) throws -> Components.Schemas.OrganizationMemberRoleUpdate {
        guard let mapped = Components.Schemas.OrganizationMemberRoleUpdate.RolePayload(
            rawValue: role
        ) else {
            throw OpenAPIMappingError.unsupportedOrganizationMemberRole(role)
        }
        return .init(role: mapped)
    }
}

extension Operations.UpdateOrganizationMemberRole.Output {
    /// Maps a generated updateOrganizationMemberRole output into the hand-written DTO.
    package func asOrganizationMemberDTO() throws -> OrganizationMemberDTO {
        switch self {
        case let .ok(ok):
            return try ok.body.json.asDomain()
        case let .default(_, problem):
            throw APIError.problem(try problem.body.applicationProblemJson.asDomain())
        }
    }
}
