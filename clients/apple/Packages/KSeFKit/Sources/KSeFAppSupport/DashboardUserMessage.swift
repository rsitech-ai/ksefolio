import Foundation
import OpenAPIRuntime

import KSeFAPI

/// Stable Overview failures suitable for user-facing status surfaces.
///
/// Generated-client failures retain request and response internals for
/// diagnostics. This classifier recursively inspects their underlying cause so
/// the UI never renders those internals or untrusted server detail.
public enum DashboardUserMessage: Equatable, Sendable {
    case network
    case forbidden
    case invalidData
    case server
    case unknown

    public static func classify(_ error: Error) -> DashboardUserMessage {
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
            return "You do not have permission to view Overview."
        case .invalidData:
            return "The server returned Overview data the app could not read. Try again."
        case .server:
            return "The server could not load Overview. Try again."
        case .unknown:
            return "Overview could not be loaded. Try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
