import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable reconciliation failures suitable for the review inbox.
///
/// Review mutations can fail through the hand-written client, generated
/// OpenAPI client, local-auth gate, or durable mutation queue. This classifier
/// keeps every one of those implementation details out of the UI.
public enum ReconciliationUserMessage: Equatable, Sendable {
    case network
    case authentication
    case forbidden
    case conflict
    case currencyMismatch
    case rateLimited
    case invalidData
    case server
    case cancelled
    case localAuthentication
    case unknown

    public static func classify(_ error: Error) -> ReconciliationUserMessage {
        if let clientError = error as? ClientError {
            return classify(clientError.underlyingError)
        }
        if let localAuthError = error as? LocalAuthError {
            switch localAuthError {
            case .cancelled:
                return .cancelled
            case .failed:
                return .localAuthentication
            }
        }
        if error is URLError {
            return .network
        }
        if error is DecodingError {
            return .invalidData
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .transport:
                return .network
            case .invalidResponse:
                return .server
            case .problem(let problem):
                if problem.isVersionConflict {
                    return .conflict
                }
                if problem.isFxMismatch {
                    return .currencyMismatch
                }
                if problem.status == 401 {
                    return .authentication
                }
                if problem.status == 403 {
                    return .forbidden
                }
                if problem.status == 429 {
                    return .rateLimited
                }
                return .server
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return .network
        }
        return .unknown
    }

    /// Classifies the bounded code stored with an offline mutation.
    ///
    /// Unknown values deliberately collapse to `.unknown`; server codes and
    /// old raw error text are never interpolated into user-facing copy.
    public static func classify(errorCode: String?) -> ReconciliationUserMessage {
        guard let errorCode else { return .unknown }
        let normalized = errorCode.lowercased()

        if normalized.hasPrefix("conflict:")
            || normalized == "resource.versionconflict"
            || normalized == "resource_version_conflict"
        {
            return .conflict
        }

        switch normalized {
        case "transport", "network", "offline":
            return .network
        case "notauthenticated":
            return .authentication
        case "capability.missing", "notauthorized", "forbidden", "unauthorized":
            return .forbidden
        case "fxmismatch":
            return .currencyMismatch
        case "ratelimited", "rate.limited", "too_many_requests":
            return .rateLimited
        case "invaliddata", "invalidresponse", "invalidmoney", "unexpectedreviewstatus":
            return .invalidData
        case "server", "serviceunavailable", "internalservererror":
            return .server
        default:
            return .unknown
        }
    }

    /// English source key; the app String Catalog supplies localized values.
    public var localizationKey: String {
        switch self {
        case .network:
            return "Could not reach the server. Check your connection and try again."
        case .authentication:
            return "The session could not be verified. Sign in again."
        case .forbidden:
            return "You do not have permission to review reconciliation suggestions."
        case .conflict:
            return "This suggestion changed on the server. Refresh and review again."
        case .currencyMismatch:
            return "Currency mismatch — confirm blocked (no FX conversion)."
        case .rateLimited:
            return "The server is receiving too many review requests. Wait a moment and try again."
        case .invalidData:
            return "The app could not read the reconciliation data. Refresh and try again."
        case .server:
            return "The server could not complete the review. Try again."
        case .cancelled:
            return "Local authentication cancelled."
        case .localAuthentication:
            return "Local authentication failed. Try again."
        case .unknown:
            return "Review failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
