import Foundation
import KSeFDomain
import Testing

@testable import KSeFAppSupport

@MainActor
@Suite struct LocalNoteSaveOutcomeTests {
    @Test func missingSessionCannotReportLocalSaveSuccess() async {
        let environment = AppEnvironment(
            secureStore: InMemorySecureStore(),
            widgetSnapshotStore: WidgetSnapshotStore(
                fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("local-note-\(UUID().uuidString).json")
            )
        )

        let outcome = await environment.enqueueLocalNote(
            invoiceID: InvoiceID(rawValue: "inv-1"),
            body: "keep this draft"
        )

        #expect(outcome == .unavailable)
        #expect(
            outcome.localizationKey
                == "Local note is unavailable. Sign in and select an organization, then try again."
        )
    }

    @Test func outcomesExposeOnlyBoundedCatalogKeys() {
        #expect(
            LocalNoteSaveOutcome.savedLocally.localizationKey
                == "Saved locally on this device."
        )
        #expect(
            LocalNoteSaveOutcome.failed.localizationKey
                == "Local note could not be saved. Keep the draft and try again."
        )
    }
}
