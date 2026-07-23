import Foundation
import KSeFAPI

/// Stable, localized enrollment failures suitable for first-run UI.
///
/// Raw API and Keychain errors can expose implementation details without
/// telling the user what they can do next. This classifier keeps those errors
/// available to diagnostics while presenting a bounded message catalog.
public enum EnrollmentUserMessage: Equatable, Sendable {
    case network
    case invalidToken
    case secureStorage
    case server
    case unknown

    public static func classify(_ error: Error) -> EnrollmentUserMessage {
        if error is SecureStoreError {
            return .secureStorage
        }
        if error is URLError {
            return .network
        }
        if let api = error as? APIError {
            switch api {
            case .transport:
                return .network
            case .problem(let problem)
                where problem.status == 400
                    || problem.status == 401
                    || problem.status == 403:
                return .invalidToken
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
            return "Could not reach the server. Check the address and your network, then try again."
        case .invalidToken:
            return "The enrollment token was rejected. Check it and try again."
        case .secureStorage:
            return "Secure storage is unavailable. Install a signed build or contact your administrator."
        case .server:
            return "The server could not complete enrollment. Try again."
        case .unknown:
            return "Enrollment failed. Try again or contact your administrator."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
