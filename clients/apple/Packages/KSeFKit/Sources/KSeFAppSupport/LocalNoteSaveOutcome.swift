import Foundation

/// Bounded result for the device-local invoice note flow.
///
/// Local notes never become server or settlement truth. The view clears its
/// draft only after `.savedLocally`; every other outcome keeps the draft
/// available for retry.
public enum LocalNoteSaveOutcome: Equatable, Sendable {
    case savedLocally
    case unavailable
    case failed

    /// English source key; the app String Catalog supplies localized values.
    public var localizationKey: String {
        switch self {
        case .savedLocally:
            return "Saved locally on this device."
        case .unavailable:
            return "Local note is unavailable. Sign in and select an organization, then try again."
        case .failed:
            return "Local note could not be saved. Keep the draft and try again."
        }
    }

    public var localizedString: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
}
