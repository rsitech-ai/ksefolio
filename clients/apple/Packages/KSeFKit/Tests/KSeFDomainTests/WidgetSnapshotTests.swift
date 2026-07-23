import Foundation
import Testing
import KSeFDomain

@Suite struct WidgetSnapshotTests {
    @Test func encodeDecodeRoundTrip() throws {
        let original = WidgetSnapshot(
            organizationID: "org-1",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            currencyCode: "PLN",
            receivablesTotal: "1200.50",
            payablesTotal: "300.00",
            overdueCount: 3,
            reviewQueueCount: 7,
            ksefSyncStatus: "known",
            ksefLastSuccessAt: "2026-07-21T10:00:00Z",
            bankImportStatus: "known",
            bankImportLastSuccessAt: "2026-07-21T09:00:00Z"
        )
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = WidgetSnapshotStore(
            fileURL: dir.appendingPathComponent(WidgetSnapshot.fileName)
        )
        try store.write(original)
        let loaded = try #require(try store.read())
        #expect(loaded.organizationID == original.organizationID)
        #expect(loaded.currencyCode == original.currencyCode)
        #expect(loaded.receivablesTotal == original.receivablesTotal)
        #expect(loaded.payablesTotal == original.payablesTotal)
        #expect(loaded.overdueCount == original.overdueCount)
        #expect(loaded.reviewQueueCount == original.reviewQueueCount)
        #expect(loaded.ksefSyncStatus == original.ksefSyncStatus)
        #expect(loaded.ksefLastSuccessAt == original.ksefLastSuccessAt)
        #expect(loaded.bankImportStatus == original.bankImportStatus)
        #expect(loaded.bankImportLastSuccessAt == original.bankImportLastSuccessAt)
        #expect(loaded.isRedacted == false)
        #expect(abs(loaded.updatedAt.timeIntervalSince1970 - original.updatedAt.timeIntervalSince1970) < 1)
    }

    @Test func redactionDropsAmountsAndCounts() {
        let full = WidgetSnapshot(
            organizationID: "org-1",
            currencyCode: "PLN",
            receivablesTotal: "999.99",
            payablesTotal: "100.00",
            overdueCount: 4,
            reviewQueueCount: 2,
            ksefSyncStatus: "known",
            ksefLastSuccessAt: "2026-07-21T10:00:00Z",
            bankImportStatus: "known",
            bankImportLastSuccessAt: "2026-07-20T10:00:00Z"
        )
        let redacted = full.redacted()
        #expect(redacted.isRedacted)
        #expect(redacted.receivablesTotal == nil)
        #expect(redacted.payablesTotal == nil)
        #expect(redacted.overdueCount == nil)
        #expect(redacted.reviewQueueCount == nil)
        #expect(redacted.ksefLastSuccessAt == nil)
        #expect(redacted.bankImportLastSuccessAt == nil)
        #expect(redacted.organizationID == "org-1")
        #expect(redacted.ksefSyncStatus == "available")
    }

    @Test func redactionPreservesUnknownSyncStatus() {
        let snap = WidgetSnapshot(
            organizationID: "org-1",
            currencyCode: "PLN",
            receivablesTotal: "1.00",
            payablesTotal: nil,
            overdueCount: 0,
            reviewQueueCount: 0,
            ksefSyncStatus: "unknown",
            ksefLastSuccessAt: nil,
            bankImportStatus: "unknown",
            bankImportLastSuccessAt: nil
        )
        let redacted = snap.redacted()
        #expect(redacted.ksefSyncStatus == "unknown")
        #expect(redacted.bankImportStatus == "unknown")
    }

    @Test func clearRemovesFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetSnapshotStore(
            fileURL: dir.appendingPathComponent("snap.json")
        )
        try store.write(
            WidgetSnapshot(
                organizationID: "x",
                currencyCode: "PLN",
                receivablesTotal: nil,
                payablesTotal: nil,
                overdueCount: 0,
                reviewQueueCount: 0,
                ksefSyncStatus: "unknown",
                ksefLastSuccessAt: nil,
                bankImportStatus: "unknown",
                bankImportLastSuccessAt: nil
            )
        )
        #expect(try store.read() != nil)
        try store.clear()
        #expect(try store.read() == nil)
    }

    @Test func deepLinkURLsMatchDesignScheme() {
        let overview = WidgetDeepLink.overview(organizationID: "org-1")
        #expect(overview.scheme == "ksef")
        #expect(overview.host == "organization")
        #expect(overview.path == "/org-1/overview")

        let review = WidgetDeepLink.review(organizationID: "org-1")
        #expect(review.path == "/org-1/reconciliation")

        let sync = WidgetDeepLink.sync(organizationID: "org-1")
        #expect(sync.path == "/org-1/operations/sync")
    }
}
