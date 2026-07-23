import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

/// High-risk actions that may require recent device-owner auth (design §§9.4, 29.3).
/// Success unlocks **local** material only — never replaces server auth/authorization.
public enum SensitiveLocalAction: String, Sendable, CaseIterable {
    case confirmSuggestion
    case rejectSuggestion
    case manualSettlement
    case splitAllocation
    case combineAllocation
    case classifyBankTransaction
    case reverseSettlement
    case reverseBankImport
    case deletionRequest
    case organizationExport
    case rawXMLDownload
    case clientPolicySave
    case organizationMemberRoleChange
}

public enum LocalAuthResult: Equatable, Sendable {
    case success
    case cancelled
    case failed(String)
    /// Simulator has no reliable biometrics; gate skipped with explicit UX.
    case skippedSimulator
    case notRequired
}

public enum LocalAuthError: Error, Equatable, LocalizedError {
    case cancelled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            // Closed catalog key; system-LA free-form stays on `.failed`.
            String(localized: "Local authentication cancelled.")
        case .failed(let message):
            message
        }
    }
}

/// Opt-out preference. Missing key → require local auth for high-risk mutations (default).
/// Org policy `requireLocalAuthForSensitiveActions == true` forces required (no opt-out).
/// When org policy is `false`, the user Settings toggle applies.
public enum LocalAuthPreference: Sendable {
    public static let skipDefaultsKey = "KSeFolioSkipLocalAuthForHighRisk"

    /// Effective requirement: org force-on beats user skip; opt-out only when policy allows.
    public static func isRequired(orgRequires: Bool?) -> Bool {
        switch orgRequires {
        case true:
            return true
        case false, nil:
            return !UserDefaults.standard.bool(forKey: skipDefaultsKey)
        }
    }

    /// UserDefaults-only (no org signal). Prefer `isRequired(orgRequires:)`.
    public static var userRequiresLocalAuth: Bool {
        isRequired(orgRequires: nil)
    }
}

public protocol LocalAuthenticating: Sendable {
    func authenticate(reason: String) async -> LocalAuthResult
}

/// Production authenticator: biometrics with device-passcode fallback.
public struct DeviceLocalAuthenticator: LocalAuthenticating {
    public init() {}

    public func authenticate(reason: String) async -> LocalAuthResult {
        #if targetEnvironment(simulator)
        // ponytail: simulator LA is unreliable / often unavailable; skip with
        // explicit result so UI can show “skipped here”, not silent success.
        return .skippedSimulator
        #else
        #if canImport(LocalAuthentication)
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` = biometrics, then passcode.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Closed catalog fallback; prefer system-LA free-form when present.
            return .failed(
                error?.localizedDescription
                    ?? String(localized: "Local authentication unavailable on this device.")
            )
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            ) { success, evaluateError in
                if success {
                    continuation.resume(returning: .success)
                    return
                }
                if let laError = evaluateError as? LAError {
                    switch laError.code {
                    case .userCancel, .appCancel, .systemCancel, .userFallback:
                        continuation.resume(returning: .cancelled)
                        return
                    default:
                        break
                    }
                }
                // System-LA free-form when present; closed catalog only as fallback.
                continuation.resume(
                    returning: .failed(
                        evaluateError?.localizedDescription
                            ?? String(localized: "Local authentication failed.")
                    )
                )
            }
        }
        #else
        return .failed(String(localized: "Local authentication unavailable on this platform."))
        #endif
        #endif
    }
}

/// Policy + authenticator. Injectable for unit tests.
public struct LocalAuthGate: Sendable {
    private let authenticator: any LocalAuthenticating
    private let isRequired: @Sendable () -> Bool

    public init(
        authenticator: any LocalAuthenticating = DeviceLocalAuthenticator(),
        isRequired: @escaping @Sendable () -> Bool = { LocalAuthPreference.userRequiresLocalAuth }
    ) {
        self.authenticator = authenticator
        self.isRequired = isRequired
    }

    public func authorize(_ action: SensitiveLocalAction, required: Bool? = nil) async -> LocalAuthResult {
        guard required ?? isRequired() else { return .notRequired }
        return await authenticator.authenticate(reason: Self.reason(for: action))
    }

    public static func reason(for action: SensitiveLocalAction) -> String {
        // Face ID / Touch ID `localizedReason` — keys live in app String Catalog.
        switch action {
        case .confirmSuggestion:
            String(localized: "Confirm this reconciliation suggestion.")
        case .rejectSuggestion:
            String(localized: "Reject this reconciliation suggestion.")
        case .manualSettlement:
            String(localized: "Record a manual settlement.")
        case .splitAllocation:
            String(localized: "Allocate a bank payment across invoices.")
        case .combineAllocation:
            String(localized: "Allocate multiple bank payments to one invoice.")
        case .classifyBankTransaction:
            String(localized: "Classify this bank transaction as duplicate or irrelevant.")
        case .reverseSettlement:
            String(localized: "Reverse a settlement.")
        case .reverseBankImport:
            String(localized: "Reverse a bank import.")
        case .deletionRequest:
            String(localized: "Request account deletion.")
        case .organizationExport:
            String(localized: "Export organization data.")
        case .rawXMLDownload:
            String(localized: "Download raw invoice XML.")
        case .clientPolicySave:
            String(localized: "Save organization client policy.")
        case .organizationMemberRoleChange:
            String(localized: "Change an organization member role.")
        }
    }
}

/// Test double — records calls; returns a configured result.
public final class MockLocalAuthenticator: LocalAuthenticating, @unchecked Sendable {
    public var result: LocalAuthResult
    public private(set) var callCount = 0
    public private(set) var lastReason: String?

    public init(result: LocalAuthResult = .success) {
        self.result = result
    }

    public func authenticate(reason: String) async -> LocalAuthResult {
        callCount += 1
        lastReason = reason
        return result
    }
}
