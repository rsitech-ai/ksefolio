import Foundation
import KSeFAPI

/// User-facing OIDC failure categories for enrollment UI (design §17).
///
/// Maps transport / PKCE / token-exchange failures to stable catalog keys without
/// leaking secrets or raw `String(describing:)` dump text.
public enum OIDCUserMessage: Equatable, Sendable {
    case cancelled
    case network
    case invalidState
    case tokenExchange
    case notConfigured
    case invalidServerURL
    case missingAuthorizationCode
    case presentationUnavailable
    case unknown

    /// Classifies OIDC / API / URLSession failures for localized surfacing.
    public static func classify(_ error: Error) -> OIDCUserMessage {
        if let flow = error as? OIDCFlowError {
            switch flow {
            case .cancelled: return .cancelled
            case .stateMismatch: return .invalidState
            case .missingAuthorizationCode: return .missingAuthorizationCode
            case .notConfigured: return .notConfigured
            case .invalidServerURL: return .invalidServerURL
            case .presentationUnavailable: return .presentationUnavailable
            }
        }
        if error is URLError {
            return .network
        }
        if let api = error as? APIError {
            switch api {
            case .transport: return .network
            case .problem, .invalidResponse: return .tokenExchange
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return .network
        }
        // ASWebAuthenticationSession non-cancel failures surface as NSError.
        if ns.domain == "com.apple.AuthenticationServices.WebAuthenticationSession" {
            return .network
        }
        return .unknown
    }

    /// English source key; must exist in `Localizable.xcstrings` (en + pl).
    public var localizationKey: String {
        switch self {
        case .cancelled:
            return "Sign-in was cancelled."
        case .network:
            return "Could not reach the identity provider. Check your network and try again."
        case .invalidState:
            return "Sign-in could not be verified (invalid state). Try again."
        case .tokenExchange:
            return "Could not complete sign-in with the server. Try again."
        case .notConfigured:
            return "Organization IdP sign-in is not enabled for this build."
        case .invalidServerURL:
            return "Enter a valid server URL, e.g. http://127.0.0.1:8080"
        case .missingAuthorizationCode:
            return "Authorization was incomplete. Try again."
        case .presentationUnavailable:
            return "Sign-in cannot open right now. Bring the app to the foreground and try again."
        case .unknown:
            return "Sign-in failed. Try again."
        }
    }

    /// Resolves against the app String Catalog when running in the app host.
    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
