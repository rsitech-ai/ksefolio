import Foundation
import Testing
import KSeFAppSupport

@Suite struct SupportBundleTests {
    @Test func supportBundleContainsSafeCodesButNoTokensOrFinancialContent() throws {
        let bundle = try SupportBundleBuilder.build(SupportBundleBuilder.fixtureWithSensitiveInputs())
        let text = try bundle.reviewText()

        #expect(text.contains("SYNC_RETRY_SCHEDULED"))
        #expect(text.contains("schemaVersion: \(SupportBundleBuilder.localSchemaVersion)"))
        #expect(text.contains("stub-embedding-v0"))
        #expect(text.contains("syncCursor.present: true"))

        #expect(!text.contains("refresh-token"))
        #expect(!text.contains("FV/2026"))
        #expect(!text.contains("PL611090"))
        #expect(!text.contains("DaneFaSensitive"))
        #expect(!text.contains("5261040828"))
        #expect(!text.contains("user prompt:"))
        #expect(!text.contains("bank title"))
        #expect(!text.contains("amount="))
        #expect(!text.contains("<Fa>"))
    }

    @Test func redactionFailsWhenSensitivePatternsLeak() {
        let leak = """
        appVersion: 1.0.0
        token: refresh-token
        iban: PL61109010140000071219812874
        xml: <Fa>DaneFaSensitive</Fa>
        invoice: FV/2026
        """
        #expect(throws: SupportBundleRedaction.Violation.self) {
            try SupportBundleRedaction.validate(leak)
        }
    }

    @Test func syncCursorStoresHashNotRawValue() throws {
        let cursor = "secret-cursor-refresh-token-PL611090"
        let meta = SyncCursorMetadata.from(cursor: cursor)
        #expect(meta.present)
        #expect(meta.length == cursor.utf8.count)
        #expect(meta.sha256Prefix.count == 12)
        #expect(!meta.sha256Prefix.contains("refresh"))
        let bundle = try SupportBundleBuilder.build(
            SupportBundleInput(
                appVersion: "1.0.0",
                osVersion: "macOS 26.0",
                deviceCapabilityClass: "desktop",
                syncCursor: cursor,
                schemaVersion: SupportBundleBuilder.localSchemaVersion
            )
        )
        let text = try bundle.reviewText()
        #expect(!text.contains(cursor))
        #expect(!text.contains("refresh-token"))
        #expect(!text.contains("PL611090"))
    }
}
