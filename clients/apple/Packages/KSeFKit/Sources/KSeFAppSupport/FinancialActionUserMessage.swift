import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable primary copy for user-initiated financial actions.
///
/// Raw server details, generated-client inputs, queue diagnostics, and
/// LocalAuthentication messages remain outside the UI boundary.
public enum FinancialActionUserMessage: Equatable, Sendable {
    case network
    case authentication
    case forbidden
    case invalidData
    case rateLimited
    case server
    case notEnrolled
    case sessionRevoked
    case localAuthCancelled
    case localAuthFailed
    case fileAccess
    case unknown

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let localAuthError = error as? LocalAuthError,
           case .cancelled = localAuthError
        {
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
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == NSUserCancelledError
        {
            return true
        }
        return false
    }

    public static func classify(_ error: Error) -> FinancialActionUserMessage {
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
                case 429:
                    return .rateLimited
                default:
                    return .server
                }
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return .network
        }
        if nsError.domain == NSCocoaErrorDomain,
           [
               NSFileNoSuchFileError,
               NSFileReadUnknownError,
               NSFileReadNoPermissionError,
               NSFileReadInvalidFileNameError,
               NSFileReadCorruptFileError,
               NSFileReadNoSuchFileError,
               NSFileReadInapplicableStringEncodingError,
               NSFileReadUnsupportedSchemeError,
               NSFileReadTooLargeError,
           ].contains(nsError.code)
        {
            return .fileAccess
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
            return "You do not have permission to view or change this content."
        case .invalidData:
            return "The server returned data the app could not read. Try again."
        case .rateLimited:
            return "Too many requests. Wait a moment and try again."
        case .server:
            return "The server could not complete the request. Try again."
        case .notEnrolled:
            return "Not enrolled"
        case .sessionRevoked:
            return "Session revoked"
        case .localAuthCancelled:
            return "Local authentication cancelled."
        case .localAuthFailed:
            return "Local authentication failed. Try again."
        case .fileAccess:
            return "The selected file could not be read. Choose it again."
        case .unknown:
            return "The request failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
