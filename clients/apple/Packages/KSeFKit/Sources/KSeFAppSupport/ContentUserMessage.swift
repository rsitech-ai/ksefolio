import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable failures for read-only financial content surfaces.
///
/// The UI receives bounded recovery guidance; transport diagnostics, generated
/// request inputs, taxpayer data, and server problem details remain internal.
public enum ContentUserMessage: Equatable, Sendable {
    case network
    case authentication
    case forbidden
    case invalidData
    case notFound
    case rateLimited
    case server
    case notEnrolled
    case sessionRevoked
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

    public static func classify(_ error: Error) -> ContentUserMessage {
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
            return "You do not have permission to view or change this content."
        case .invalidData:
            return "The server returned data the app could not read. Try again."
        case .notFound:
            return "This content is no longer available. Refresh and try again."
        case .rateLimited:
            return "Too many requests. Wait a moment and try again."
        case .server:
            return "The server could not complete the request. Try again."
        case .notEnrolled:
            return "Not enrolled"
        case .sessionRevoked:
            return "Session revoked"
        case .unknown:
            return "The request failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
