import Foundation

/// UserDefaults / AppStorage key for screen privacy mode (design §29.4).
/// Non-sensitive preference — not a credential.
public enum PrivacyModePreference: Sendable {
    public static let defaultsKey = "KSeFolioPrivacyModeEnabled"

    public static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }
}

/// Masks amounts, counterparties, and bank remittance free-form when privacy mode is on (design §§9.1, 29.4).
public enum PrivacyMasking: Sendable {
    public static let maskedAmountPlaceholder = "••••"
    public static let maskedCounterpartyPlaceholder = "Hidden"
    public static let maskedRemittancePlaceholder = "Hidden"

    /// Amount display string, or a fixed placeholder when masking.
    public static func amount(_ displayText: String, enabled: Bool) -> String {
        enabled ? maskedAmountPlaceholder : displayText
    }

    /// Counterparty name, or a fixed placeholder when masking.
    public static func counterparty(_ name: String, enabled: Bool) -> String {
        enabled ? maskedCounterpartyPlaceholder : name
    }

    /// Bank transfer title / remittance free-form, or a fixed placeholder when masking.
    public static func remittance(_ text: String, enabled: Bool) -> String {
        enabled ? maskedRemittancePlaceholder : text
    }
}
