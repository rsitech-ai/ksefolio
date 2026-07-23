import Foundation
import Testing

@testable import KSeFSync
import KSeFDomain
import KSeFTestSupport

private let demoOrg = OrganizationID(rawValue: "org-demo")

@Suite struct ClientSyncEngineTests {
    @Test func syncsToHighWaterMarkInPages() async throws {
        let feed = ScriptedChangeFeed(allChanges: SyntheticFixtures.changes(count: 450))
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store, pageLimit: 200)

        let outcome = try await engine.synchronize(organizationID: demoOrg)

        #expect(outcome.pagesApplied == 3)
        #expect(outcome.changesApplied == 450)
        #expect(outcome.cursor == "450")
        #expect(await store.records.count == 450)
        #expect(await store.cursors[demoOrg.rawValue] == "450")
    }

    @Test func crashBeforeCommitDoesNotAdvanceCursorAndResumeIsIdempotent() async throws {
        let feed = ScriptedChangeFeed(allChanges: SyntheticFixtures.changes(count: 300))
        let store = InMemorySyncStore()
        await store.setCrashOnApplyNumber(2)
        let engine = ClientSyncEngine(feed: feed, store: store, pageLimit: 100)

        await #expect(throws: InMemorySyncStore.SimulatedCrash.self) {
            _ = try await engine.synchronize(organizationID: demoOrg)
        }
        // First page committed, second page crashed before commit.
        #expect(await store.cursors[demoOrg.rawValue] == "100")
        #expect(await store.records.count == 100)

        // Resume: the same second page is re-fetched and applied exactly once.
        await store.setCrashOnApplyNumber(nil)
        let outcome = try await engine.synchronize(organizationID: demoOrg)
        #expect(outcome.cursor == "300")
        #expect(await store.records.count == 300)
    }

    @Test func deletesApplyTombstones() async throws {
        var changes = SyntheticFixtures.changes(count: 2)
        changes.append(
            ResourceChange(
                sequence: 3,
                resourceType: "invoice",
                resourceID: "inv-1",
                operation: .delete,
                resourceVersion: "v2"
            )
        )
        let feed = ScriptedChangeFeed(allChanges: changes)
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store)

        _ = try await engine.synchronize(organizationID: demoOrg)

        #expect(await store.records["invoice/inv-1"] == nil)
        #expect(await store.records["invoice/inv-2"] != nil)
    }

    @Test func repeatSyncWhenCaughtUpAppliesNothing() async throws {
        let feed = ScriptedChangeFeed(allChanges: SyntheticFixtures.changes(count: 5))
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store)

        _ = try await engine.synchronize(organizationID: demoOrg)
        let applyCountAfterFirst = await store.applyCount
        let second = try await engine.synchronize(organizationID: demoOrg)

        #expect(second.changesApplied == 0)
        #expect(await store.applyCount == applyCountAfterFirst)
        #expect(second.cursor == "5")
    }

    @Test func emptyFeedCatchesUpAndStabilizes() async throws {
        let feed = ScriptedChangeFeed(allChanges: [])
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store)

        // First pass may commit the initial cursor, but applies no changes.
        let first = try await engine.synchronize(organizationID: demoOrg)
        #expect(first.changesApplied == 0)

        // Once the cursor is persisted, further passes are no-ops.
        let second = try await engine.synchronize(organizationID: demoOrg)
        #expect(second.pagesApplied == 0)
        #expect(second.changesApplied == 0)
    }

    @Test func cursorsAreIsolatedPerOrganization() async throws {
        let feed = ScriptedChangeFeed(allChanges: SyntheticFixtures.changes(count: 5))
        let store = InMemorySyncStore()
        let engine = ClientSyncEngine(feed: feed, store: store)
        let orgA = OrganizationID(rawValue: "org-a")
        let orgB = OrganizationID(rawValue: "org-b")

        _ = try await engine.synchronize(organizationID: orgA)
        #expect(await store.cursors[orgA.rawValue] == "5")
        #expect(await store.cursors[orgB.rawValue] == nil)

        // Org B starts from nil independently — does not inherit org A's cursor.
        #expect(try await store.savedCursor(for: orgB) == nil)
        _ = try await engine.synchronize(organizationID: orgB)
        #expect(await store.cursors[orgA.rawValue] == "5")
        #expect(await store.cursors[orgB.rawValue] == "5")
    }
}
