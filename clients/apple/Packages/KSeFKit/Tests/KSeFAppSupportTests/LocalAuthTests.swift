import Foundation
import Testing
@testable import KSeFAppSupport

@Suite(.serialized) struct LocalAuthGateTests {
    @Test func skipsAuthenticatorWhenPolicyDisabled() async {
        let mock = MockLocalAuthenticator(result: .failed("should not run"))
        let gate = LocalAuthGate(authenticator: mock, isRequired: { false })
        let result = await gate.authorize(.confirmSuggestion)
        #expect(result == .notRequired)
        #expect(mock.callCount == 0)
    }

    @Test func callsAuthenticatorWhenRequired() async {
        let mock = MockLocalAuthenticator(result: .success)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        let result = await gate.authorize(.manualSettlement)
        #expect(result == .success)
        #expect(mock.callCount == 1)
        #expect(mock.lastReason == LocalAuthGate.reason(for: .manualSettlement))
    }

    @Test func organizationExportUsesDistinctReason() async {
        let mock = MockLocalAuthenticator(result: .success)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.organizationExport) == .success)
        #expect(mock.lastReason == LocalAuthGate.reason(for: .organizationExport))
        #expect(mock.lastReason == "Export organization data.")
    }

    @Test func clientPolicySaveUsesDistinctReason() async {
        let mock = MockLocalAuthenticator(result: .success)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.clientPolicySave) == .success)
        #expect(mock.lastReason == LocalAuthGate.reason(for: .clientPolicySave))
        #expect(mock.lastReason == "Save organization client policy.")
    }

    @Test func organizationMemberRoleChangeUsesDistinctReason() async {
        let mock = MockLocalAuthenticator(result: .success)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.organizationMemberRoleChange) == .success)
        #expect(mock.lastReason == LocalAuthGate.reason(for: .organizationMemberRoleChange))
        #expect(mock.lastReason == "Change an organization member role.")
    }

    @Test func adminActionsRequireAuthenticatorWhenEnabled() async {
        let mock = MockLocalAuthenticator(result: .cancelled)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.clientPolicySave) == .cancelled)
        #expect(await gate.authorize(.organizationMemberRoleChange) == .cancelled)
        #expect(mock.callCount == 2)
    }

    @Test func propagatesCancellation() async {
        let mock = MockLocalAuthenticator(result: .cancelled)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.deletionRequest) == .cancelled)
    }

    @Test func propagatesFailure() async {
        let mock = MockLocalAuthenticator(result: .failed("locked out"))
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.rawXMLDownload) == .failed("locked out"))
    }

    @Test func simulatorSkipAllowsProceed() async {
        let mock = MockLocalAuthenticator(result: .skippedSimulator)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { true })
        #expect(await gate.authorize(.reverseSettlement) == .skippedSimulator)
    }

    @Test func everyActionHasNonEmptyReason() {
        for action in SensitiveLocalAction.allCases {
            #expect(!LocalAuthGate.reason(for: action).isEmpty)
        }
    }

    @Test func preferenceDefaultsToRequired() {
        let key = LocalAuthPreference.skipDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        UserDefaults.standard.removeObject(forKey: key)
        #expect(LocalAuthPreference.userRequiresLocalAuth)
        UserDefaults.standard.set(true, forKey: key)
        #expect(!LocalAuthPreference.userRequiresLocalAuth)
        UserDefaults.standard.set(false, forKey: key)
        #expect(LocalAuthPreference.userRequiresLocalAuth)
    }

    @Test func orgPolicyTrueForcesRequiredDespiteUserSkip() {
        let key = LocalAuthPreference.skipDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        UserDefaults.standard.set(true, forKey: key)
        #expect(LocalAuthPreference.isRequired(orgRequires: true))
        #expect(!LocalAuthPreference.isRequired(orgRequires: false))
        UserDefaults.standard.set(false, forKey: key)
        #expect(LocalAuthPreference.isRequired(orgRequires: false))
    }

    @Test func authorizeHonorsRequiredOverride() async {
        let mock = MockLocalAuthenticator(result: .success)
        let gate = LocalAuthGate(authenticator: mock, isRequired: { false })
        #expect(await gate.authorize(.confirmSuggestion, required: true) == .success)
        #expect(mock.callCount == 1)
        #expect(await gate.authorize(.confirmSuggestion, required: false) == .notRequired)
        #expect(mock.callCount == 1)
    }

    @Test func skipDefaultsKeyIsStable() {
        #expect(LocalAuthPreference.skipDefaultsKey == "KSeFolioSkipLocalAuthForHighRisk")
    }

    @Test func closedErrorDescriptionsUseCatalogKeys() {
        // Package host resolves to English source keys; app Bundle supplies PL.
        #expect(LocalAuthError.cancelled.errorDescription == "Local authentication cancelled.")
        #expect(
            LocalAuthError.failed("Local authentication failed.").errorDescription
                == "Local authentication failed."
        )
        #expect(
            LocalAuthError.failed("Local authentication unavailable on this device.")
                .errorDescription
                == "Local authentication unavailable on this device."
        )
        #expect(
            LocalAuthError.failed("Local authentication unavailable on this platform.")
                .errorDescription
                == "Local authentication unavailable on this platform."
        )
        // System-LA free-form stays pass-through (not catalogued).
        #expect(
            LocalAuthError.failed("Biometry is locked out.").errorDescription
                == "Biometry is locked out."
        )
    }
}
