import SwiftUI
import KSeFAppSupport
import KSeFDomain
import KSeFIntelligence

/// Pending reconciliation suggestions with confirm/reject and conflict UX.
/// Display order may use Core ML advisory ranking; settlements stay server-side.
struct ReconciliationInboxView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @State private var selectedSuggestionID: SuggestionID?
    #endif
    @State private var rejectTarget: ReconciliationSuggestion?
    @State private var rejectReason = ""
    @State private var displayedSuggestions: [ReconciliationSuggestion] = []
    @State private var anomalyByID: [SuggestionID: AnomalyAssessment] = [:]

    var body: some View {
        suggestionList
            .overlay {
                if displayedSuggestions.isEmpty {
                    ContentUnavailableView(
                        "No suggestions",
                        systemImage: "checkmark.circle",
                        description: Text("Import a bank statement or refresh the inbox.")
                    )
                }
            }
            .refreshable {
                await environment.refreshReconciliationInbox()
                await applyRanking()
            }
            .toolbar {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await environment.refreshReconciliationInbox()
                        await applyRanking()
                    }
                }
                // ponytail: ⌘R reserved for org refresh (menu §8.8); ⇧⌘R opens this inbox.
                .accessibilityLabel(Text("Refresh review inbox"))
                .accessibilityHint(Text("Reloads pending reconciliation suggestions from the server."))
                .accessibilityIdentifier(A11yID.reviewRefresh)
            }
            .navigationTitle("Review")
            .ksefDynamicTypeFriendly()
            .task {
                if environment.suggestions.isEmpty {
                    await environment.refreshReconciliationInbox()
                }
                await applyRanking()
            }
            .onChange(of: environment.suggestions) { _, _ in
                Task { await applyRanking() }
            }
            .onChange(of: environment.intelligenceUserSettings) { _, _ in
                Task { await refreshAnomalies(for: displayedSuggestions) }
            }
            .alert(
                "Reject suggestion",
                isPresented: Binding(
                    get: { rejectTarget != nil },
                    set: { if !$0 { rejectTarget = nil } }
                )
            ) {
                TextField("Reason (optional)", text: $rejectReason)
                Button("Cancel", role: .cancel) { rejectTarget = nil }
                Button("Reject", role: .destructive) {
                    guard let suggestion = rejectTarget else { return }
                    let reason = rejectReason.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await environment.rejectSuggestion(
                            suggestion,
                            reason: reason.isEmpty ? nil : reason
                        )
                    }
                    rejectTarget = nil
                }
            } message: {
                Text("Rejection does not change settlement. You can review again after refresh.")
            }
    }

    @ViewBuilder
    private var suggestionList: some View {
        #if os(macOS)
        List(selection: $selectedSuggestionID) {
            suggestionListContent
        }
        .focusedValue(\.selectedSuggestionID, selectedSuggestionID)
        #else
        List {
            suggestionListContent
        }
        #endif
    }

    @ViewBuilder
    private var suggestionListContent: some View {
        if let message = environment.reviewErrorMessage {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
        }
        if let notice = environment.localAuthNotice {
            Section {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
        }
        if environment.pendingMutationCount > 0 {
            Section {
                Label(
                    "\(environment.pendingMutationCount) queued action(s) — not server-confirmed",
                    systemImage: "clock.arrow.circlepath"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                if !environment.conflictedMutationIDs.isEmpty {
                    Label(
                        "\(environment.conflictedMutationIDs.count) conflict(s) need review",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
            }
        }
        ForEach(displayedSuggestions) { suggestion in
            SuggestionRow(
                suggestion: suggestion,
                anomalies: anomalyByID[suggestion.id]?.indicators ?? [],
                isSubmitting: environment.submittingSuggestionIDs.contains(suggestion.id),
                reduceMotion: reduceMotion,
                onConfirm: {
                    Task { await environment.confirmSuggestion(suggestion) }
                },
                onReject: {
                    rejectReason = ""
                    rejectTarget = suggestion
                }
            )
            #if os(macOS)
            .tag(Optional(suggestion.id))
            .contextMenu {
                Button("Open in New Window") {
                    openWindow(
                        id: MacSceneID.reconciliationDetail.rawValue,
                        value: suggestion.id
                    )
                }
                Button("Open Linked Invoice in New Window") {
                    openWindow(
                        id: MacSceneID.invoiceDetail.rawValue,
                        value: suggestion.invoiceID
                    )
                }
            }
            #endif
        }
    }

    private func applyRanking() async {
        let source = environment.suggestions
        guard !source.isEmpty else {
            displayedSuggestions = []
            anomalyByID = [:]
            return
        }
        do {
            let ranked = try await environment.rankReviewCandidates(source)
            let byID = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
            displayedSuggestions = ranked.compactMap { byID[$0.id] }
        } catch {
            displayedSuggestions = source
        }
        await refreshAnomalies(for: displayedSuggestions)
    }

    private func refreshAnomalies(for suggestions: [ReconciliationSuggestion]) async {
        guard environment.anomalyIndicatorsAvailable else {
            anomalyByID = [:]
            return
        }
        var next: [SuggestionID: AnomalyAssessment] = [:]
        for suggestion in suggestions {
            let assessment = await environment.anomalyAssessment(for: suggestion)
            if !assessment.indicators.isEmpty {
                next[suggestion.id] = assessment
            }
        }
        anomalyByID = next
    }
}

struct SuggestionRow: View {
    let suggestion: ReconciliationSuggestion
    var anomalies: [AnomalyIndicator] = []
    let isSubmitting: Bool
    var reduceMotion: Bool = false
    let onConfirm: () -> Void
    let onReject: () -> Void
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    private var fxBlocked: Bool {
        suggestion.features.contains { $0.code == "FX_MISMATCH" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Invoice \(suggestion.invoiceID.rawValue)")
                        .font(.headline)
                        .lineLimit(1)
                    Text("Bank tx \(suggestion.bankTransactionID.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(suggestion.confidence)")
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .accessibilityLabel(
                        String(
                            localized: "Confidence \(suggestion.confidence)",
                            comment: "Review row confidence; PL: Pewność %lld"
                        )
                    )
            }
            if fxBlocked {
                // Reuse settlement FX catalog key (no duplicate inbox-only wording).
                Label(
                    String(localized: "Bank and invoice currencies differ — confirm blocked (no FX conversion)"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityLabel(
                    Text("FX mismatch: Bank and invoice currencies differ — confirm blocked")
                )
                .accessibilityHint(Text("Confirm is blocked — currencies differ, no FX conversion."))
                .accessibilityIdentifier(A11yID.reviewFxMismatch)
            }
            ForEach(anomalies) { indicator in
                Label(indicator.message, systemImage: "exclamationmark.bubble")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(A11yID.reviewAnomalyBadge)
                    .accessibilityLabel(
                        String(
                            localized: "Advisory: \(indicator.message)",
                            comment: "Anomaly badge a11y; PL: Informacja: %@"
                        )
                    )
            }
            if let amount = suggestion.proposedAmount {
                let amountText = PrivacyMasking.amount(amount.displayText, enabled: privacyMode)
                Text(amountText)
                    .font(.body)
                    .ksefMoneyLabel()
                    .privacySensitive()
                    .accessibilityLabel(
                        String(
                            localized: "Proposed \(amountText)",
                            comment: "Review proposed amount; PL: Proponowane %@"
                        )
                    )
            }
            if !suggestion.features.isEmpty {
                Text(suggestion.features.map(\.code).joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Text("engine \(suggestion.engineVersion) · v\(suggestion.resourceVersion)")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
            HStack {
                Button("Confirm", action: onConfirm)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(isSubmitting || fxBlocked)
                    .accessibilityLabel(Text("Confirm suggestion"))
                    .accessibilityHint(Text("Records the proposed allocation and reduces available bank amount."))
                    .accessibilityIdentifier(A11yID.reviewConfirm)
                Button("Reject", role: .destructive, action: onReject)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(isSubmitting)
                    .accessibilityLabel(Text("Reject suggestion"))
                    .accessibilityHint(Text("Does not change settlement — optional reason; you can review again after refresh."))
                    .accessibilityIdentifier(A11yID.reviewReject)
                if isSubmitting {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
        .opacity(isSubmitting && !reduceMotion ? 0.7 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isSubmitting)
    }
}
