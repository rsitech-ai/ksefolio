import SwiftUI
import KSeFDomain

/// Focused invoice for macOS menu commands (design §8.8 ⌥⌘I).
private struct SelectedInvoiceIDKey: FocusedValueKey {
    typealias Value = InvoiceID
}

/// Focused reconciliation suggestion for optional detail windows (§8.1).
private struct SelectedSuggestionIDKey: FocusedValueKey {
    typealias Value = SuggestionID
}

extension FocusedValues {
    var selectedInvoiceID: InvoiceID? {
        get { self[SelectedInvoiceIDKey.self] }
        set { self[SelectedInvoiceIDKey.self] = newValue }
    }

    var selectedSuggestionID: SuggestionID? {
        get { self[SelectedSuggestionIDKey.self] }
        set { self[SelectedSuggestionIDKey.self] = newValue }
    }
}
