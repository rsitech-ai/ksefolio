import Testing

import KSeFDomain
@testable import KSeFAppSupport

@Suite
struct OrganizationScopedLoadIDTests {
    @Test
    func organizationSwitchChangesViewLoadIdentity() {
        let resourceID = "invoice:inv-1"
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")

        let first = OrganizationScopedLoadID(
            organizationID: orgA,
            resourceID: resourceID
        )
        let same = OrganizationScopedLoadID(
            organizationID: orgA,
            resourceID: resourceID
        )
        let switched = OrganizationScopedLoadID(
            organizationID: orgB,
            resourceID: resourceID
        )

        #expect(first == same)
        #expect(first != switched)
    }

    @Test
    func resourceSwitchChangesViewLoadIdentity() {
        let organizationID = OrganizationID(rawValue: "org-a")

        let reports = OrganizationScopedLoadID(
            organizationID: organizationID,
            resourceID: "reports"
        )
        let members = OrganizationScopedLoadID(
            organizationID: organizationID,
            resourceID: "members"
        )

        #expect(reports != members)
    }

    @Test
    func loadStateRejectsCompletionsFromThePreviousOrganization() {
        let orgA = OrganizationScopedLoadID(
            organizationID: OrganizationID(rawValue: "org-a"),
            resourceID: "reports"
        )
        let orgB = OrganizationScopedLoadID(
            organizationID: OrganizationID(rawValue: "org-b"),
            resourceID: "reports"
        )
        var state = OrganizationScopedLoadState()

        let requestA = state.start(orgA)
        #expect(requestA.scopeChanged)
        #expect(state.accepts(requestA))
        #expect(state.isActive(orgA))

        let requestB = state.start(orgB)
        #expect(requestB.scopeChanged)
        #expect(!state.accepts(requestA))
        #expect(state.accepts(requestB))
        #expect(!state.isActive(orgA))
        #expect(state.isActive(orgB))

        let newerRequestB = state.start(orgB)
        #expect(!newerRequestB.scopeChanged)
        #expect(!state.accepts(requestB))
        #expect(state.accepts(newerRequestB))
    }

    @Test
    func childActionTokenExpiresWhenTheScopeOrLoadGenerationChanges() {
        let orgA = OrganizationScopedLoadID(
            organizationID: OrganizationID(rawValue: "org-a"),
            resourceID: "invoice:inv-1"
        )
        let orgB = OrganizationScopedLoadID(
            organizationID: OrganizationID(rawValue: "org-b"),
            resourceID: "invoice:inv-1"
        )
        var state = OrganizationScopedLoadState()

        _ = state.start(orgA)
        let actionA = state.currentRequest(for: orgA)
        #expect(actionA != nil)
        #expect(actionA.map(state.accepts) == true)

        _ = state.start(orgB)
        #expect(actionA.map(state.accepts) == false)
        #expect(state.currentRequest(for: orgA) == nil)

        let actionB = state.currentRequest(for: orgB)
        #expect(actionB.map(state.accepts) == true)
        _ = state.start(orgB)
        #expect(actionB.map(state.accepts) == false)
    }
}
