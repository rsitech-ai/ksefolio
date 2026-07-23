import SwiftUI
import WidgetKit
import KSeFDomain

@main
struct KSeFolioWidgetBundle: WidgetBundle {
    var body: some Widget {
        CashOverviewWidget()
        OverdueCountWidget()
        ReviewQueueWidget()
        SyncHealthWidget()
    }
}

// MARK: - Cash overview

struct CashOverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.ksefolio.community.cash", provider: SnapshotProvider()) { entry in
            CashOverviewView(entry: entry)
                .widgetURL(entry.snapshot.map { WidgetDeepLink.overview(organizationID: $0.organizationID) })
        }
        .configurationDisplayName("Cash overview")
        .description("Receivables and payables totals.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct CashOverviewView: View {
    var entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cash")
                .font(.headline)
            if let snap = entry.display {
                if snap.isRedacted {
                    Text("Receivables ••••")
                    Text("Payables ••••")
                } else {
                    labeled("Receivables", amount: snap.receivablesTotal, currency: snap.currencyCode)
                    labeled("Payables", amount: snap.payablesTotal, currency: snap.currencyCode)
                }
            } else {
                Text("Open KSeFolio to sync")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func labeled(_ title: LocalizedStringKey, amount: String?, currency: String) -> some View {
        HStack {
            Text(title).font(.caption)
            Spacer()
            Text(amount.map { "\($0) \(currency)" } ?? "—")
                .font(.caption.monospacedDigit())
        }
    }
}

// MARK: - Overdue count

struct OverdueCountWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.ksefolio.community.overdue", provider: SnapshotProvider()) { entry in
            CountWidgetView(
                title: "Overdue",
                value: entry.display.flatMap { $0.isRedacted ? nil : $0.overdueCount },
                redacted: entry.display?.isRedacted == true
            )
            .widgetURL(entry.snapshot.map { WidgetDeepLink.overview(organizationID: $0.organizationID) })
        }
        .configurationDisplayName("Overdue")
        .description("Count of overdue invoices.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        #else
        .supportedFamilies([.systemSmall])
        #endif
    }
}

// MARK: - Review queue

struct ReviewQueueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.ksefolio.community.review", provider: SnapshotProvider()) { entry in
            CountWidgetView(
                title: "Review",
                value: entry.display.flatMap { $0.isRedacted ? nil : $0.reviewQueueCount },
                redacted: entry.display?.isRedacted == true
            )
            .widgetURL(entry.snapshot.map { WidgetDeepLink.review(organizationID: $0.organizationID) })
        }
        .configurationDisplayName("Review queue")
        .description("Pending reconciliation suggestions.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        #else
        .supportedFamilies([.systemSmall])
        #endif
    }
}

struct CountWidgetView: View {
    let title: LocalizedStringKey
    let value: Int?
    let redacted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if redacted {
                Text("—").font(.largeTitle.monospacedDigit())
            } else if let value {
                Text("\(value)").font(.largeTitle.monospacedDigit())
            } else {
                Text("—")
                    .font(.title)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

// MARK: - Sync health

struct SyncHealthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.ksefolio.community.sync", provider: SnapshotProvider()) { entry in
            SyncHealthView(entry: entry)
                .widgetURL(entry.snapshot.map { WidgetDeepLink.sync(organizationID: $0.organizationID) })
        }
        .configurationDisplayName("Sync health")
        .description("KSeF and bank-import freshness.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SyncHealthView: View {
    var entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sync").font(.headline)
            if let snap = entry.display {
                // Reuse Overview freshness label keys (KSeF / Bank import).
                row("KSeF", status: snap.ksefSyncStatus, at: snap.ksefLastSuccessAt)
                row("Bank import", status: snap.bankImportStatus, at: snap.bankImportLastSuccessAt)
            } else {
                Text("Open KSeFolio to sync")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func row(_ title: LocalizedStringKey, status: String, at: String?) -> some View {
        HStack {
            Text(title).font(.caption)
            Spacer()
            if let at, !at.isEmpty {
                Text(at).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(status).font(.caption.monospaced())
            }
        }
    }
}
