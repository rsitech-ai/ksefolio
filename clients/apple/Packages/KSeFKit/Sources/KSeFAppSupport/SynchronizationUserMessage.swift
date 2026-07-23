import Foundation
import KSeFAPI
import OpenAPIRuntime

/// Stable synchronization failures suitable for user-facing status surfaces.
///
/// The underlying error remains available to diagnostics, while the UI gets a
/// bounded message that does not disclose URLSession, transport, or server
/// implementation details.
public enum SynchronizationUserMessage: Equatable, Sendable {
    case network
    case forbidden
    case invalidData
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

    public static func classify(_ error: Error) -> SynchronizationUserMessage {
        if let clientError = error as? ClientError {
            return classify(clientError.underlyingError)
        }
        if error is URLError {
            return .network
        }
        if error is DecodingError {
            return .invalidData
        }
        if let api = error as? APIError {
            switch api {
            case .transport:
                return .network
            case .problem(let problem) where problem.status == 401 || problem.status == 403:
                return .forbidden
            case .problem, .invalidResponse:
                return .server
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return .network
        }
        return .unknown
    }

    /// English source key; the app String Catalog supplies localized values.
    public var localizationKey: String {
        switch self {
        case .network:
            return "Could not reach the server. Check your connection and try again."
        case .forbidden:
            return "You do not have permission to synchronize this organization."
        case .invalidData:
            return "The server returned synchronization data the app could not read. Try again."
        case .server:
            return "The server could not complete synchronization. Try again."
        case .unknown:
            return "Synchronization failed. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
