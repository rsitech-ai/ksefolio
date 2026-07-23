import Foundation
import Testing

import KSeFAPI
import KSeFOpenAPIGenerated
import KSeFOpenAPIMappers

/// Façade spike: fourteenth mutating write — updateOrganizationMemberRole
/// (org member role PUT) path + closed role + ok / problem.
///
/// Sibling of listOrganizationMembers on the generated path. Hand-written
/// `KSeFAPIClient.updateOrganizationMemberRole` stays shipping default;
/// apps unlinked. Write path extended, not cutover.
struct OpenAPIUpdateOrganizationMemberRoleFacadeTests {
    /// Whole-second UTC so generated Date → ISO8601Format ≡ wire string.
    private static let memberJSON = Data(
        """
        {
          "userID": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "email": "acct@example.com",
          "displayName": "Accountant",
          "role": "administrator",
          "createdAt": "2026-07-02T10:00:00Z"
        }
        """.utf8
    )

    @Test func facadeStubMapsPathBodyAndOkResponse() async throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let generated = try decoder.decode(
            Components.Schemas.OrganizationMember.self,
            from: Self.memberJSON
        )
        let handwritten = try JSONDecoder().decode(
            OrganizationMemberDTO.self,
            from: Self.memberJSON
        )

        let facade = OpenAPIUpdateOrganizationMemberRoleFacade { input in
            #expect(input.path.organizationID == "org-members-1")
            #expect(input.path.userID == "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
            guard case let .json(body) = input.body else {
                Issue.record("expected json body")
                throw APIError.invalidResponse
            }
            #expect(body.role == .administrator)
            return .ok(.init(body: .json(generated)))
        }

        let member = try await facade.updateOrganizationMemberRole(
            organizationID: "org-members-1",
            userID: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
            role: "administrator"
        )
        #expect(member == handwritten)
        #expect(member.role == "administrator")
        #expect(member.displayName == "Accountant")
        #expect(member.createdAt == "2026-07-02T10:00:00Z")
    }

    @Test func facadeRejectsUnsupportedRole() async throws {
        let facade = OpenAPIUpdateOrganizationMemberRoleFacade { _ in
            Issue.record("stub should not be called")
            throw APIError.invalidResponse
        }

        await #expect(throws: OpenAPIMappingError.unsupportedOrganizationMemberRole("superadmin")) {
            _ = try await facade.updateOrganizationMemberRole(
                organizationID: "org-1",
                userID: "user-1",
                role: "superadmin"
            )
        }
    }

    @Test func facadeMapsProblemOutputToAPIError() async throws {
        let problem = Components.Schemas.Problem(
            _type: "https://ksef.example/problems/forbidden",
            title: "Forbidden",
            status: 403,
            code: "organization.manage_denied",
            detail: "Missing organization.manage",
            traceID: "trace-member-role-1"
        )
        let facade = OpenAPIUpdateOrganizationMemberRoleFacade { _ in
            .default(
                statusCode: 403,
                .init(body: .applicationProblemJson(problem))
            )
        }

        do {
            _ = try await facade.updateOrganizationMemberRole(
                organizationID: "org-1",
                userID: "user-1",
                role: "viewer"
            )
            Issue.record("expected APIError.problem")
        } catch let APIError.problem(details) {
            #expect(details == problem.asDomain())
            #expect(details.status == 403)
            #expect(details.code == "organization.manage_denied")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }
}
