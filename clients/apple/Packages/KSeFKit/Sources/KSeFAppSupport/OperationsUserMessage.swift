import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable failures for sync-run, dead-letter, and audit Operations surfaces.
///
/// Generated-client inputs and backend diagnostic details remain available to
/// diagnostics, but never become primary UI copy.
public enum OperationsUserMessage: Equatable, Sendable {
    case network
    case authentication
    case forbidden
    case invalidData
    case notFound
    case rateLimited
    case server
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

    public static func classify(_ error: Error) -> OperationsUserMessage {
        if let clientError = error as? ClientError {
            return classify(clientError.underlyingError)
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
            return "You do not have permission to view or manage Operations."
        case .invalidData:
            return "The server returned Operations data the app could not read. Try again."
        case .notFound:
            return "This job is no longer available. Refresh Operations."
        case .rateLimited:
            return "Too many Operations requests. Wait a moment and try again."
        case .server:
            return "The server could not complete the Operations request. Try again."
        case .unknown:
            return "The Operations request failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }

    public static let lastAttemptFailedLocalizationKey =
        "Last attempt failed. Use the job ID to inspect server logs."

    public static var lastAttemptFailedLocalizedString: String {
        String(localized: String.LocalizationValue(lastAttemptFailedLocalizationKey))
    }
}
