import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable failures for organization settings, privacy, and connection screens.
///
/// Transport diagnostics, generated-client inputs, server problem details,
/// and system authentication text never become primary Settings UI copy.
public enum SettingsUserMessage: Equatable, Sendable {
    case network
    case authentication
    case forbidden
    case invalidData
    case notFound
    case rateLimited
    case server
    case notEnrolled
    case sessionRevoked
    case localAuthCancelled
    case localAuthFailed
    case unknown

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let clientError = error as? ClientError {
            return isCancellation(clientError.underlyingError)
        }
        if let apiError = error as? APIError,
           case .transport(let underlyingError) = apiError
        {
            return isCancellation(underlyingError)
        }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled
        }
        return false
    }

    public static func classify(_ error: Error) -> SettingsUserMessage {
        if let clientError = error as? ClientError {
            return classify(clientError.underlyingError)
        }
        if let sessionError = error as? SessionError {
            switch sessionError {
            case .notEnrolled:
                return .notEnrolled
            case .sessionRevoked:
                return .sessionRevoked
            }
        }
        if let localAuthError = error as? LocalAuthError {
            switch localAuthError {
            case .cancelled:
                return .localAuthCancelled
            case .failed:
                return .localAuthFailed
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
                switch problem.status {
                case 401:
                    return .authentication
                case 403:
                    return .forbidden
                case 404:
                    return .notFound
                case 429:
                    return .rateLimited
                default:
                    return .server
                }
            }
        }
        if (error as NSError).domain == NSURLErrorDomain {
            return .network
        }
        return .unknown
    }

    public var localizationKey: String {
        switch self {
        case .network:
            return "Could not reach the server. Check your connection and try again."
        case .authentication:
            return "The session could not be verified. Sign in again."
        case .forbidden:
            return "You do not have permission to view or change this setting."
        case .invalidData:
            return "The server returned Settings data the app could not read. Try again."
        case .notFound:
            return "This setting is no longer available. Refresh and try again."
        case .rateLimited:
            return "Too many Settings requests. Wait a moment and try again."
        case .server:
            return "The server could not complete the Settings request. Try again."
        case .notEnrolled:
            return "Not enrolled"
        case .sessionRevoked:
            return "Session revoked"
        case .localAuthCancelled:
            return "Local authentication cancelled."
        case .localAuthFailed:
            return "Local authentication failed."
        case .unknown:
            return "The Settings request failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
