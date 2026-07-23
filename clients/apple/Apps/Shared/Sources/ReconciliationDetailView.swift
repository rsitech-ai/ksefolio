import SwiftUI
import KSeFAppSupport
import KSeFDomain
import KSeFIntelligence

/// Side-by-side bank vs invoice comparison for one suggestion (design §8.6).
///
/// Confirm/reject go through `AppEnvironment` so LocalAuth + MutationQueue
/// stay shared with the inbox and other windows.
struct ReconciliationDetailView: View {
    let suggestionID: SuggestionID
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false
    @State private var rejectReason = ""
    @State private var showReject = false
    @State private var showConfirm = false
    @State private var amountDraft = PartialAllocationAmountDraft()
    @State private var confirmAmountError: String?
    @State private var showClassify = false
    @State private var classifyDraft = ClassifyBankTransactionDraft()
    @State private var anomalyIndicators: [AnomalyIndicator] = []

    private var suggestion: ReconciliationSuggestion? {
        environment.suggestions.first { $0.id == suggestionID }
    }

    private var model: ReconciliationComparisonModel? {
        guard let suggestion else { return nil }
        return ReconciliationComparisonMapping.make(
            suggestion: suggestion,
            bank: environment.bankTransaction(id: suggestion.bankTransactionID),
            invoice: environment.invoice(id: suggestion.invoiceID)
        )
    }

    var body: some View {
        Group {
            if let suggestion, let model {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let notice = environment.localAuthNotice {
                            Label(notice, systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                        header(model)
                        if let fx = model.fxMismatchSummary {
                            Label(fx, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.callout)
                                .accessibilityLabel(Text("FX mismatch: \(fx)"))
                                .accessibilityHint(Text("Confirm is blocked — currencies differ, no FX conversion."))
                                .accessibilityIdentifier(A11yID.reviewFxMismatch)
                        }
                        ForEach(anomalyIndicators) { indicator in
                            Label(indicator.message, systemImage: "exclamationmark.bubble")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                                .accessibilityIdentifier(A11yID.reviewAnomalyBadge)
                                .accessibilityLabel(
                                    String(
                                        localized: "Advisory: \(indicator.message)",
                                        comment: "Anomaly badge a11y; PL: Informacja: %@"
                                    )
                                )
                        }
                        evidenceChips(model.evidenceChips)
                        comparisonColumns(model)
                        actions(suggestion, fxBlocked: model.fxMismatchBlocked)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .focusedValue(\.selectedSuggestionID, suggestion.id)
                .focusedValue(\.selectedInvoiceID, suggestion.invoiceID)
            } else {
                ContentUnavailableView(
                    "Suggestion unavailable",
                    systemImage: "checkmark.circle",
                    description: Text("It may have been reviewed or cleared after refresh.")
                )
            }
        }
        .navigationTitle("Reconciliation")
        .task {
            await ensureCachedSidesLoaded()
            await refreshAnomalies()
        }
        .onChange(of: environment.intelligenceUserSettings) { _, _ in
            Task { await refreshAnomalies() }
        }
        .alert("Reject suggestion", isPresented: $showReject) {
            TextField("Reason (optional)", text: $rejectReason)
            Button("Cancel", role: .cancel) {}
            Button("Reject", role: .destructive) {
                guard let suggestion else { return }
                let reason = rejectReason.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    await environment.rejectSuggestion(
                        suggestion,
                        reason: reason.isEmpty ? nil : reason
                    )
                }
            }
        } message: {
            Text("Rejection does not change settlement.")
        }
        .alert("Confirm allocation", isPresented: $showConfirm) {
            TextField("Amount", text: $amountDraft.amountText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Cancel", role: .cancel) {}
            Button("Confirm") {
                guard let suggestion else { return }
                guard let max = confirmMaxAmount(for: suggestion) else {
                    Task { await environment.confirmSuggestion(suggestion) }
                    return
                }
                switch amountDraft.validated(max: max) {
                case .failure(let error):
                    confirmAmountError = error.description
                case .success(let amount):
                    confirmAmountError = nil
                    // Full max → omit amount (server default); else send partial.
                    let wire: Money? = amount.decimalValue == max.decimalValue ? nil : amount
                    Task { await environment.confirmSuggestion(suggestion, amount: wire) }
                }
            }
        } message: {
            if let max = suggestion.flatMap(confirmMaxAmount(for:)) {
                Text(
                    "Allocate up to \(max.displayText). Enter less to leave the invoice partially paid; bank available is reduced by the allocated amount only."
                )
            } else {
                Text("Confirm this match? Bank available is reduced by the allocated amount.")
            }
        }
    }

    @ViewBuilder
    private func header(_ model: ReconciliationComparisonModel) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    "Confidence \(model.confidence)",
                    comment: "Recon detail confidence; PL: Pewność %lld"
                )
                    .font(.title2.monospacedDigit().weight(.semibold))
                if let proposed = model.proposedAmountText {
                    Text(
                        "Proposed \(PrivacyMasking.amount(proposed, enabled: privacyMode))",
                        comment: "Recon detail proposed amount; PL: Proponowane %@"
                    )
                        .font(.body.monospacedDigit())
                }
                Text(
                    "engine \(model.engineVersion) · v\(model.resourceVersion)",
                    comment: "Recon engine/version footer; PL: silnik %@ · v%@"
                )
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            #if os(macOS)
            Button("Open invoice window") {
                openWindow(id: MacSceneID.invoiceDetail.rawValue, value: model.invoiceID)
            }
            .buttonStyle(.bordered)
            #endif
        }
    }

    @ViewBuilder
    private func evidenceChips(_ chips: [ReconciliationEvidenceChip]) -> some View {
        if chips.isEmpty {
            Text("No deterministic evidence features on this suggestion.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            // ponytail: LazyVGrid wrap; FlowLayout when chip density matters.
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(chips, id: \.code) { chip in
                    // Domain keeps English catalog keys; localize at display.
                    let label = String(localized: String.LocalizationValue(chip.label))
                    Label {
                        Text(
                            String(
                                localized: "\(label) · +\(chip.points)",
                                comment: "Evidence chip label + points; PL: %@ · +%lld"
                            )
                        )
                            .font(.caption.weight(.medium))
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.quaternary, in: Capsule())
                    .accessibilityLabel(
                        String(
                            localized: "\(label), \(chip.points) points",
                            comment: "Evidence chip a11y; PL: %@, %lld pkt"
                        )
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Deterministic evidence"))
        }
    }

    @ViewBuilder
    private func comparisonColumns(_ model: ReconciliationComparisonModel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                panel(
                    title: String(localized: "Bank transaction"),
                    available: model.bankAvailable,
                    lines: model.bankLines,
                    maskCounterparty: true
                )
                panel(
                    title: String(localized: "Invoice"),
                    available: model.invoiceAvailable,
                    lines: model.invoiceLines,
                    maskCounterparty: true
                )
            }
            VStack(alignment: .leading, spacing: 16) {
                panel(
                    title: String(localized: "Bank transaction"),
                    available: model.bankAvailable,
                    lines: model.bankLines,
                    maskCounterparty: true
                )
                panel(
                    title: String(localized: "Invoice"),
                    available: model.invoiceAvailable,
                    lines: model.invoiceLines,
                    maskCounterparty: true
                )
            }
        }
    }

    @ViewBuilder
    private func panel(
        title: String,
        available: Bool,
        lines: [ReconciliationDetailLine],
        maskCounterparty: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                if !available {
                    Text("Cached miss")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            ForEach(lines, id: \.label) { line in
                VStack(alignment: .leading, spacing: 2) {
                    // Domain keeps English catalog keys; localize at display.
                    Text(String(localized: String.LocalizationValue(line.label)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(displayValue(line, maskCounterparty: maskCounterparty))
                        .font(.body)
                        .textSelection(.enabled)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func displayValue(
        _ line: ReconciliationDetailLine,
        maskCounterparty: Bool
    ) -> String {
        // Switch on English catalog keys (stable identity; not display locale).
        switch line.label {
        case "Amount", "Gross", "Open", "Available", "Unmatched remainder":
            return PrivacyMasking.amount(line.value, enabled: privacyMode)
        case "Counterparty" where maskCounterparty:
            return PrivacyMasking.counterparty(line.value, enabled: privacyMode)
        case "Remittance":
            return PrivacyMasking.remittance(line.value, enabled: privacyMode)
        case "Direction", "Status":
            return String(localized: String.LocalizationValue(line.value))
        default:
            return line.value
        }
    }

    @ViewBuilder
    private func actions(_ suggestion: ReconciliationSuggestion, fxBlocked: Bool) -> some View {
        let submitting = environment.submittingSuggestionIDs.contains(suggestion.id)
        VStack(alignment: .leading, spacing: 8) {
            if let confirmAmountError {
                Label(confirmAmountError, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            HStack {
                Button("Confirm") {
                    confirmAmountError = nil
                    if let max = confirmMaxAmount(for: suggestion) {
                        amountDraft = PartialAllocationAmountDraft(defaultingTo: max)
                    } else {
                        amountDraft = PartialAllocationAmountDraft()
                    }
                    showConfirm = true
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(submitting || fxBlocked)
                .accessibilityLabel(Text("Confirm suggestion"))
                .accessibilityHint(Text("Records the proposed allocation and reduces available bank amount."))
                .accessibilityIdentifier(A11yID.reviewConfirm)

                Button("Reject", role: .destructive) {
                    rejectReason = ""
                    showReject = true
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(submitting)
                .accessibilityLabel(Text("Reject suggestion"))
                .accessibilityHint(Text("Does not change settlement — optional reason; you can review again after refresh."))
                .accessibilityIdentifier(A11yID.reviewReject)

                if let bank = environment.bankTransaction(id: suggestion.bankTransactionID),
                   environment.canCreateSettlement,
                   bank.availableAmount.decimalValue > 0,
                   bank.classification == nil
                {
                    Button("Classify…") {
                        classifyDraft = ClassifyBankTransactionDraft()
                        showClassify = true
                    }
                    .disabled(submitting || environment.submittingClassifyBankIDs.contains(bank.id))
                    .accessibilityLabel(Text("Classify bank transaction"))
                    .accessibilityHint(Text("Opens classify sheet — removes from unmatched without a settlement."))
                    .accessibilityIdentifier(A11yID.bankClassify)
                }

                if submitting {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .buttonStyle(.bordered)
            .opacity(submitting && !reduceMotion ? 0.7 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: submitting)
        }
        .sheet(isPresented: $showClassify) {
            if let bank = environment.bankTransaction(id: suggestion.bankTransactionID) {
                ClassifyBankTransactionSheet(transaction: bank, draft: $classifyDraft) {
                    showClassify = false
                }
            }
        }
    }

    /// max allocatable = min(bank available, invoice open); nil if sides not cached.
    private func confirmMaxAmount(for suggestion: ReconciliationSuggestion) -> Money? {
        guard let bank = environment.bankTransaction(id: suggestion.bankTransactionID),
              let invoice = environment.invoice(id: suggestion.invoiceID),
              bank.availableAmount.currency == invoice.openAmount.currency
        else { return suggestion.proposedAmount }
        if bank.availableAmount.decimalValue <= invoice.openAmount.decimalValue {
            return bank.availableAmount
        }
        return invoice.openAmount
    }

    /// Prefer in-memory / LocalStore projections; on miss fetch by id
    /// (org-scoped session header) instead of paginating the full bank list.
    private func ensureCachedSidesLoaded() async {
        if environment.suggestions.isEmpty {
            await environment.refreshReconciliationInbox()
        }
        guard let suggestion = environment.suggestions.first(where: { $0.id == suggestionID })
        else { return }

        let bankMissing = environment.bankTransaction(id: suggestion.bankTransactionID) == nil
        let invoiceMissing = environment.invoice(id: suggestion.invoiceID) == nil
        if bankMissing || invoiceMissing {
            await environment.reloadCachedFinancialProjections()
        }
        if environment.bankTransaction(id: suggestion.bankTransactionID) == nil
            || environment.invoice(id: suggestion.invoiceID) == nil
        {
            await environment.ensureReconciliationSides(
                bankID: suggestion.bankTransactionID,
                invoiceID: suggestion.invoiceID
            )
        }
    }

    private func refreshAnomalies() async {
        guard environment.anomalyIndicatorsAvailable,
              let suggestion
        else {
            anomalyIndicators = []
            return
        }
        let assessment = await environment.anomalyAssessment(for: suggestion)
        anomalyIndicators = assessment.indicators
    }
}
