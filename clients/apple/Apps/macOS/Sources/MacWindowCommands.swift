import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Menu commands that open typed detail windows (design §§8.1, 8.8).
struct MacWindowCommands: Commands {
    @FocusedValue(\.selectedInvoiceID) private var selectedInvoiceID
    @FocusedValue(\.selectedSuggestionID) private var selectedSuggestionID
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Open Selected Invoice in New Window") {
                guard let selectedInvoiceID else { return }
                openWindow(id: MacSceneID.invoiceDetail.rawValue, value: selectedInvoiceID)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(selectedInvoiceID == nil)

            Button("Open Selected Suggestion in New Window") {
                guard let selectedSuggestionID else { return }
                openWindow(
                    id: MacSceneID.reconciliationDetail.rawValue,
                    value: selectedSuggestionID
                )
            }
            .disabled(selectedSuggestionID == nil)
        }
    }
}
