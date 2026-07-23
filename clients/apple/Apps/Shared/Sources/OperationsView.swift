import Foundation
import SwiftUI
import KSeFAPI
import KSeFAppSupport

/// Sync health + dead-letter jobs + audit log (design §7 Operations).
struct OperationsView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        List {
            Section {
                LabeledContent {
                    Text(syncStatusLabel)
                        .foregroundStyle(syncStatusColor)
                } label: {
                    Text("Status", comment: "Operations sync status label (EN); PL: Status")
                }
                LabeledContent {
                    Text(environment.lastCursor ?? "—")
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .textSelection(.enabled)
                } label: {
                    Text("Change cursor", comment: "Operations cursor label; PL: Kursor zmian")
                }
                if environment.isLiveSyncDegraded {
                    Label(
                        String(
                            localized: "Live events unavailable — polling change cursor",
                            comment: "Degraded SSE; PL: Brak zdarzeń na żywo — odpytywanie kursora"
                        ),
                        systemImage: "antenna.radiowaves.left.and.right.slash"
                    )
                    .foregroundStyle(.orange)
                    .font(.callout)
                    .accessibilityLabel(Text("Live events unavailable — polling change cursor"))
                    .accessibilityHint(Text("Server-sent events are down; the client polls the change cursor instead."))
                    .accessibilityIdentifier(A11yID.operationsDegradedSync)
                }
                if let error = environment.lastSyncError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            } header: {
                Text("Client sync", comment: "Operations section; PL: Synchronizacja klienta")
            }

            Section {
                if let dashboard = environment.dashboard {
                    FreshnessStatusRow(title: "KSeF", freshness: dashboard.ksefSync)
                    FreshnessStatusRow(
                        title: String(
                            localized: "Bank import",
                            comment: "Operations freshness; PL: Import bankowy"
                        ),
                        freshness: dashboard.bankImport
                    )
                } else if let message = environment.dashboardErrorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                } else {
                    Text(
                        "Synchronize to load freshness.",
                        comment: "Operations empty freshness; PL: Zsynchronizuj, aby wczytać świeżość."
                    )
                    .foregroundStyle(.secondary)
                }
            } header: {
                Text("Dashboard freshness", comment: "Operations section; PL: Świeżość pulpitu")
            }


            Section {
                if environment.canEnqueueSync {
                    Button {
                        Task { await environment.enqueueSync() }
                    } label: {
                        Label(
                            String(
                                localized: "Trigger KSeF sync",
                                comment: "Operations sync enqueue; PL: Uruchom synchronizację KSeF"
                            ),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                    .disabled(environment.isEnqueueingSync)
                    .accessibilityLabel(Text("Trigger KSeF sync"))
                    .accessibilityHint(Text("Enqueues a KSeF sync run for this organization."))
                    .accessibilityIdentifier(A11yID.operationsTriggerSync)
                }
                if let message = environment.syncRunsErrorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
                if environment.syncRuns.isEmpty,
                   environment.syncRunsErrorMessage == nil
                {
                    Text(
                        "No sync runs yet.",
                        comment: "Operations empty sync runs; PL: Brak przebiegów synchronizacji."
                    )
                    .foregroundStyle(.secondary)
                }
                ForEach(environment.syncRuns) { run in
                    SyncRunRow(run: run)
                }
            } header: {
                Text("KSeF sync runs", comment: "Operations section; PL: Przebiegi synchronizacji KSeF")
            }

            if environment.canManageDeadLetters {
                Section {
                    if let message = environment.deadLettersErrorMessage {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                    if environment.deadLetterJobs.isEmpty,
                       environment.deadLettersErrorMessage == nil
                    {
                        Text(
                            "No dead-lettered jobs.",
                            comment: "Operations empty DLQ; PL: Brak zadań w kolejce błędów."
                        )
                        .foregroundStyle(.secondary)
                    }
                    ForEach(environment.deadLetterJobs) { job in
                        DeadLetterJobRow(job: job)
                    }
                } header: {
                    Text("Dead-letter jobs", comment: "Operations section; PL: Zadania błędne")
                }
            }

            if environment.canReadAudit {
                Section {
                    if let message = environment.auditErrorMessage {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                    if environment.auditEvents.isEmpty,
                       environment.auditErrorMessage == nil
                    {
                        Text(
                            "No audit events yet.",
                            comment: "Operations empty audit; PL: Brak zdarzeń audytu."
                        )
                        .foregroundStyle(.secondary)
                    }
                    ForEach(environment.auditEvents) { event in
                        AuditEventRow(event: event)
                    }
                } header: {
                    Text("Audit log", comment: "Operations section; PL: Dziennik audytu")
                }
            }
        }
        .navigationTitle(
            Text("Operations", comment: "Operations screen title; PL: Operacje")
        )
        .refreshable {
            await refresh()
        }
        .toolbar {
            Button {
                Task { await refresh() }
            } label: {
                Label(
                    String(localized: "Refresh", comment: "Toolbar; PL: Odśwież"),
                    systemImage: "arrow.clockwise"
                )
            }
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(Text("Refresh operations"))
            .accessibilityHint(Text("Reloads dashboard freshness, sync runs, dead-letter jobs, and audit events."))
            .accessibilityIdentifier(A11yID.operationsRefresh)
        }
        .ksefDynamicTypeFriendly()
        .task {
            await refresh()
        }
    }

    private var syncStatusLabel: String {
        if environment.isLiveSyncDegraded {
            return String(
                localized: "Degraded (polling)",
                comment: "Sync state when SSE lost; PL: Obniżona (odpytywanie)"
            )
        }
        switch environment.state {
        case .unenrolled:
            return String(localized: "Unenrolled", comment: "Sync state; PL: Niezarejestrowany")
        case .syncing:
            return String(localized: "Syncing", comment: "Sync state; PL: Synchronizacja")
        case .ready:
            return String(localized: "Ready", comment: "Sync state; PL: Gotowy")
        case .failed:
            return String(localized: "Failed", comment: "Sync state; PL: Błąd")
        }
    }

    private var syncStatusColor: Color {
        if environment.isLiveSyncDegraded { return .orange }
        switch environment.state {
        case .ready: return .primary
        case .syncing: return .secondary
        case .failed: return .red
        case .unenrolled: return .secondary
        }
    }

    private func refresh() async {
        await environment.refreshDashboard()
        await environment.refreshSyncRuns()
        await environment.refreshDeadLetters()
        await environment.refreshAuditEvents()
    }
}

private struct FreshnessStatusRow: View {
    let title: String
    let freshness: SyncFreshnessDTO

    var body: some View {
        let valueText: String = {
            if !freshness.isUnknown, let at = freshness.lastSuccessAt {
                return at
            }
            return SyncFreshnessStatusLabel.display(freshness.status)
        }()
        LabeledContent(title) {
            if !freshness.isUnknown, let at = freshness.lastSuccessAt {
                Text(at)
                    .font(.caption.monospaced())
                    .lineLimit(1)
            } else if freshness.isUnknown {
                Text(SyncFreshnessStatusLabel.display(freshness.status))
                    .foregroundStyle(.orange)
                    .fontWeight(.medium)
            } else {
                Text(SyncFreshnessStatusLabel.display(freshness.status))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(valueText)")
    }
}


private struct SyncRunRow: View {
    let run: SyncRunDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(SyncRunStatusLabel.display(run.status))
                    .font(.body.weight(.medium))
                Spacer()
                Text(run.startedAt)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let skipReason = run.skipReason, !skipReason.isEmpty {
                Text(SyncRunStatusLabel.skipReason(skipReason))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if run.errorQuarantineCount > 0 {
                Text(
                    String(
                        localized: "quarantine \(run.errorQuarantineCount)",
                        comment: "Sync run quarantine count; PL: kwarantanna %lld"
                    )
                )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.orange)
            }
            Text(run.id)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

private struct DeadLetterJobRow: View {
    @Environment(AppEnvironment.self) private var environment
    let job: DeadLetterJobDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(DeadLetterJobKindLabel.display(job.kind))
                    .font(.body.weight(.medium))
                Spacer()
                Text(
                    String(
                        localized: "attempts \(job.attempt)",
                        comment: "Dead-letter attempt count; PL: próby %lld"
                    )
                )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(job.id)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if job.lastError?.isEmpty == false {
                Text(OperationsUserMessage.lastAttemptFailedLocalizedString)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
            if environment.canManageDeadLetters {
                Button {
                    Task { await environment.requeueDeadLetter(id: job.id) }
                } label: {
                    Text("Requeue", comment: "Dead-letter requeue; PL: Ponów")
                }
                .disabled(environment.requeueingJobIDs.contains(job.id))
                .accessibilityLabel(Text("Requeue dead-letter job"))
                .accessibilityHint(Text("Returns this failed job to the worker queue for another attempt."))
                .accessibilityIdentifier(A11yID.operationsRequeue)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct AuditEventRow: View {
    let event: AuditEventDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(AuditActionLabel.display(event.action))
                    .font(.body.weight(.medium))
                Spacer()
                Text(event.occurredAt)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text("\(AuditResourceTypeLabel.display(event.resourceType)) · \(event.resourceID)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("#\(event.sequence)")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
