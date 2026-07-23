import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Dedicated reconciliation suggestion window (design §8.1 / §8.9).
///
/// Hosts the shared side-by-side comparison; confirm/reject stay on the
/// shared `AppEnvironment` so MutationQueue / LocalAuth match the inbox.
struct ReconciliationDetailWindow: View {
    let suggestionID: SuggestionID

    var body: some View {
        ReconciliationDetailView(suggestionID: suggestionID)
            .frame(minWidth: 640, minHeight: 420)
    }
}
