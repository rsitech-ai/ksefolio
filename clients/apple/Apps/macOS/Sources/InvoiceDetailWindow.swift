import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Dedicated invoice window content (design §8.1 / §8.9).
///
/// Reads the live `AppEnvironment` projection — never a view-local copy —
/// so resource versions and pending mutations match every other window.
struct InvoiceDetailWindow: View {
    let invoiceID: InvoiceID
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Group {
            if let invoice = environment.invoice(id: invoiceID) {
                InvoiceDetailView(invoice: invoice)
            } else {
                InvoiceDetailView(invoiceID: invoiceID)
            }
        }
        .focusedValue(\.selectedInvoiceID, invoiceID)
        .frame(minWidth: 420, minHeight: 480)
    }
}
