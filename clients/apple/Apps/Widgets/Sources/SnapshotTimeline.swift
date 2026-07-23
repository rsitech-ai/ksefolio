import Foundation
import WidgetKit
import KSeFDomain

/// Shared timeline entry for all KSeFolio widgets.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let family: WidgetFamily

    var display: WidgetSnapshot? {
        guard let snapshot else { return nil }
        #if os(iOS)
        // Lock-screen / accessory families always use the redacted view.
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            return snapshot.redacted()
        default:
            return snapshot
        }
        #else
        return snapshot
        #endif
    }
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(
            date: Date(),
            snapshot: WidgetSnapshot(
                organizationID: "placeholder",
                currencyCode: "PLN",
                receivablesTotal: "0.00",
                payablesTotal: "0.00",
                overdueCount: 0,
                reviewQueueCount: 0,
                ksefSyncStatus: "unknown",
                ksefLastSuccessAt: nil,
                bankImportStatus: "unknown",
                bankImportLastSuccessAt: nil
            ),
            family: context.family
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(load(family: context.family))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = load(family: context.family)
        // Best-effort refresh; main app writes on sync/dashboard/review.
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func load(family: WidgetFamily) -> SnapshotEntry {
        // When App Group is unavailable (unsigned Debug), default() uses a
        // sandbox path the extension cannot share — read returns nil.
        let snapshot = (try? WidgetSnapshotStore.default().read()) ?? nil
        return SnapshotEntry(date: Date(), snapshot: snapshot, family: family)
    }
}
