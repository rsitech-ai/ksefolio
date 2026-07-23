import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFDomain
import KSeFIntelligence

/// Sectioned invoice detail (design §§8.5 / 9.3). Fetches on open; offline
/// falls back to the cached summary without inventing settlements.
struct InvoiceDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    let seed: InvoiceSummary?

    private let invoiceID: InvoiceID

    @State private var detail: InvoiceDetailDTO?
    @State private var usedOfflineFallback = false
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var aiSummary: GeneratedSummary?
    @State private var aiSummaryError: String?
    @State private var isSummarizing = false
    @State private var pendingReverseEvent: SettlementEventDTO?
    @State private var reverseReason = "Correction"
    @State private var isDownloadingSource = false
    @State private var sourceDownloadMessage: String?
    @State private var localNoteDraft = ""
    @State private var localNoteOutcome: LocalNoteSaveOutcome?
    @State private var isSavingLocalNote = false
    @State private var localNoteIdempotencyKey = UUID()
    @State private var pairExposure: CorrectionPairExposure?
    @State private var isLoadingPairExposure = false
    @State private var loadState = OrganizationScopedLoadState()

    init(invoice: InvoiceSummary) {
        seed = invoice
        invoiceID = invoice.id
    }

    init(invoiceID: InvoiceID, seed: InvoiceSummary? = nil) {
        self.seed = seed
        self.invoiceID = invoiceID
    }

    private var loadID: OrganizationScopedLoadID {
        OrganizationScopedLoadID(
            organizationID: environment.selectedOrganizationID,
            resourceID: "invoice:\(invoiceID.rawValue)"
        )
    }

    private var summary: InvoiceSummary? {
        guard let selectedOrganizationID = environment.selectedOrganizationID else {
            return nil
        }
        if let detail,
           detail.summary.organizationID == selectedOrganizationID
        {
            return detail.summary
        }
        guard seed?.organizationID == selectedOrganizationID else {
            return nil
        }
        return seed
    }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }

            if usedOfflineFallback {
                Section {
                    Label(
                        "Showing cached summary — settlements and detail fields need a network refresh.",
                        systemImage: "icloud.slash"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if let summary {
                summarySection(summary)
                advisorySummarySection(summary)
                paymentSection(summary)
                counterpartySection(summary)
                datesAndAmountsSection(summary)
                pairExposureSection
                relatedSection
                settlementsSection
                manualSettlementLink(summary)
                pendingReviewSection
                localNoteSection
                sourceSection(summary)
            } else if isLoading {
                Section {
                    ProgressView("Loading invoice…")
                }
            }
        }
        .navigationTitle(summary?.invoiceNumber ?? String(localized: "Invoice"))
        .ksefDynamicTypeFriendly()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(macOS)
        .focusedValue(\.selectedInvoiceID, invoiceID)
        .toolbar {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                openWindow(id: MacSceneID.invoiceDetail.rawValue, value: invoiceID)
            }
            .help("Open selected invoice in a new window (⌥⌘I)")
        }
        #endif
        .refreshable { await load() }
        .task(id: loadID) {
            await load()
        }
        .overlay {
            if summary == nil, !isLoading, errorMessage == nil {
                ContentUnavailableView(
                    "Invoice unavailable",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Synchronize or open this invoice while online.")
                )
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func summarySection(_ summary: InvoiceSummary) -> some View {
        Section("Summary") {
            LabeledContent("Number", value: summary.invoiceNumber)
            LabeledContent("Direction") {
                Text(directionLabel(summary.direction))
            }
            LabeledContent("Payment") {
                PaymentStateBadge(state: summary.paymentState)
            }
            LabeledContent("Gross") {
                Text(maskedAmount(summary.grossAmount))
                    .font(.body.monospacedDigit())
                    .ksefMoneyLabel()
                    .privacySensitive()
            }
            LabeledContent("Open") {
                Text(maskedAmount(summary.openAmount))
                    .font(.body.monospacedDigit())
                    .ksefMoneyLabel()
                    .privacySensitive()
            }
            if let excess = overpaidExcess(for: summary) {
                LabeledContent("Overpaid by") {
                    Text(maskedAmount(excess))
                        .font(.body.monospacedDigit())
                        .ksefMoneyLabel()
                        .foregroundStyle(.orange)
                        .privacySensitive()
                }
            }
        }
    }

    /// Optional prose summary. FM when eligible; otherwise a deterministic
    /// template. Settlements are never mutated from this surface.
    @ViewBuilder
    private func advisorySummarySection(_ summary: InvoiceSummary) -> some View {
        Section {
            if let aiSummary {
                Text(aiSummary.text)
                    .font(.body)
                Text(
                    "\(aiSummary.provenance.providerID) · \(aiSummary.provenance.execution.rawValue)"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else if let aiSummaryError {
                Text(aiSummaryError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                guard let request = loadState.currentRequest(for: loadID) else {
                    return
                }
                Task {
                    await runAdvisorySummary(for: summary, request: request)
                }
            } label: {
                if isSummarizing {
                    ProgressView()
                } else {
                    Label(
                        environment.foundationModelsSummaryAvailable
                            ? "Generate summary"
                            : "Show template summary",
                        systemImage: "text.alignleft"
                    )
                }
            }
            .disabled(isSummarizing)
            .accessibilityLabel(
                Text(
                    environment.foundationModelsSummaryAvailable
                        ? "Generate summary"
                        : "Show template summary"
                )
            )
            .accessibilityHint(Text("Advisory only — does not change settlements."))
            .accessibilityIdentifier(A11yID.invoiceDetailGenerateSummary)
        } header: {
            Text(
                String(
                    localized: environment.foundationModelsSummaryAvailable
                        ? "Advisory summary"
                        : "Template summary"
                )
            )
        } footer: {
            Text("Advisory only — not settlement truth. Source fields remain above.")
                .font(.caption2)
        }
    }

    @ViewBuilder
    private func paymentSection(_ summary: InvoiceSummary) -> some View {
        Section("Payment and due") {
            LabeledContent("State") {
                PaymentStateBadge(state: summary.paymentState)
            }
            if let due = summary.dueDate {
                LabeledContent("Due date", value: due)
            } else {
                LabeledContent("Due date", value: "—")
            }
            LabeledContent("Open balance") {
                Text(maskedAmount(summary.openAmount))
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
            if let excess = overpaidExcess(for: summary) {
                LabeledContent("Overpaid by") {
                    Text(maskedAmount(excess))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.orange)
                        .privacySensitive()
                }
            }
            if let accounts = detail?.bankAccounts, !accounts.isEmpty {
                ForEach(accounts, id: \.self) { account in
                    LabeledContent("Bank account") {
                        Text(account).font(.caption.monospaced())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func counterpartySection(_ summary: InvoiceSummary) -> some View {
        Section("Counterparty") {
            LabeledContent("Name", value: maskedCounterparty(summary.counterpartyName))
            if let nip = summary.counterpartyNIP {
                LabeledContent("NIP", value: maskedCounterparty(nip))
            }
        }
    }

    @ViewBuilder
    private func datesAndAmountsSection(_ summary: InvoiceSummary) -> some View {
        Section("Dates and amounts") {
            LabeledContent("Issue date", value: summary.issueDate)
            if let sale = detail?.saleDate {
                LabeledContent("Sale date", value: sale)
            }
            if let due = summary.dueDate {
                LabeledContent("Due date", value: due)
            }
            LabeledContent("Gross") {
                Text(maskedAmount(summary.grossAmount))
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
            if let vat = detail?.vatAmount {
                LabeledContent("VAT") {
                    Text(maskedAmount(vat))
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
            }
            LabeledContent("Open") {
                Text(maskedAmount(summary.openAmount))
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
        }
    }

    /// Display-only conservation of open amounts across correction peers.
    @ViewBuilder
    private var pairExposureSection: some View {
        if isLoadingPairExposure {
            Section("Pair exposure") {
                ProgressView("Loading linked opens…")
            }
        } else if let pairExposure {
            Section {
                switch pairExposure.aggregate {
                case .sum(let total):
                    LabeledContent("Open (group)") {
                        Text(maskedAmount(total))
                            .font(.body.monospacedDigit())
                            .privacySensitive()
                    }
                case .mixedCurrency:
                    Text("Mixed currencies — opens shown per document (not summed).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(pairExposure.lines) { line in
                    LabeledContent(pairExposureLineLabel(for: line.invoiceID)) {
                        Text(maskedAmount(line.openAmount))
                            .font(.body.monospacedDigit())
                            .privacySensitive()
                    }
                }
            } header: {
                Text("Pair exposure")
            } footer: {
                Text("Display only — settlements stay per document.")
                    .font(.caption2)
            }
        }
    }

    @ViewBuilder
    private var relatedSection: some View {
        let relations = detail?.documentRelations ?? []
        if !relations.isEmpty {
            Section("Corrections and related") {
                ForEach(relations) { relation in
                    NavigationLink {
                        InvoiceDetailView(
                            invoiceID: relation.invoiceID,
                            seed: environment.cachedInvoice(id: relation.invoiceID)
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(relation.displayLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Label(
                                relatedLabel(for: relation.invoiceID),
                                systemImage: relation.role == .correctionOf
                                    || relation.role == .correctedBy
                                    ? "doc.badge.ellipsis"
                                    : "link"
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var settlementsSection: some View {
        let events = detail?.settlements ?? []
        Section("Payments and settlements") {
            if events.isEmpty {
                Text(
                    String(
                        localized: usedOfflineFallback
                            ? "Settlements unavailable offline."
                            : "No confirmed settlements yet."
                    )
                )
                    .foregroundStyle(.secondary)
            } else {
                ForEach(events, id: \.id) { event in
                    SettlementRow(event: event)
                    if environment.canReverseSettlement,
                       !usedOfflineFallback,
                       event.isReversible(among: events)
                    {
                        let pending = environment.submittingSettlementReversalIDs.contains(event.id)
                        Button(role: .destructive) {
                            pendingReverseEvent = event
                        } label: {
                            if pending {
                                Label("Reversal pending…", systemImage: "clock")
                            } else {
                                Label("Reverse", systemImage: "arrow.uturn.backward")
                            }
                        }
                        .disabled(pending)
                        .accessibilityLabel(Text(pending ? "Reversal pending…" : "Reverse"))
                        .accessibilityHint(Text("Requires online confirmation and local authentication."))
                        .accessibilityIdentifier(A11yID.invoiceDetailReverseSettlement)
                    }
                }
            }
            if let message = environment.settlementReversalErrorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
        .confirmationDialog(
            "Reverse this settlement?",
            isPresented: Binding(
                get: { pendingReverseEvent != nil },
                set: { if !$0 { pendingReverseEvent = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Reverse", role: .destructive) {
                guard let event = pendingReverseEvent,
                      let version = detail?.summary.resourceVersion ?? seed?.resourceVersion
                else { return }
                let id = event.id
                pendingReverseEvent = nil
                guard let request = loadState.currentRequest(for: loadID) else {
                    return
                }
                Task {
                    guard loadState.accepts(request) else { return }
                    let ok = await environment.reverseSettlement(
                        settlementEventID: id,
                        reason: reverseReason,
                        expectedResourceVersion: version
                    )
                    guard loadState.accepts(request) else { return }
                    if ok { await load() }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingReverseEvent = nil
            }
        } message: {
            if let event = pendingReverseEvent {
                Text(
                    String(
                        localized: "\(SettlementKindLabel.display(event.kind)) · \(maskedAmount(event.amount)). Requires online confirmation."
                    )
                )
            }
        }
    }


    @ViewBuilder
    private func manualSettlementLink(_ summary: InvoiceSummary) -> some View {
        if environment.canCreateSettlement, !usedOfflineFallback {
            Section {
                NavigationLink {
                    ManualSettlementEditorView(
                        invoiceID: invoiceID,
                        currency: summary.openAmount.currency,
                        expectedResourceVersion: summary.resourceVersion,
                        openAmount: summary.openAmount
                    )
                } label: {
                    if environment.submittingManualSettlementInvoiceIDs.contains(invoiceID) {
                        Label("Manual settlement pending…", systemImage: "clock")
                    } else {
                        Label("Record manual settlement", systemImage: "banknote")
                    }
                }
                .disabled(environment.submittingManualSettlementInvoiceIDs.contains(invoiceID))
                .accessibilityLabel(
                    Text(
                        environment.submittingManualSettlementInvoiceIDs.contains(invoiceID)
                            ? "Manual settlement pending…"
                            : "Record manual settlement"
                    )
                )
                .accessibilityIdentifier(A11yID.invoiceDetailRecordManualSettlement)

                #if os(macOS)
                NavigationLink {
                    CombineAllocationEditorView(
                        invoiceID: invoiceID,
                        currency: summary.openAmount.currency,
                        expectedResourceVersion: summary.resourceVersion,
                        openAmount: summary.openAmount
                    )
                } label: {
                    if environment.submittingCombineAllocationInvoiceIDs.contains(invoiceID) {
                        Label("Combine payments pending…", systemImage: "clock")
                    } else {
                        Label("Allocate bank payments…", systemImage: "arrow.triangle.merge")
                    }
                }
                .disabled(
                    environment.submittingCombineAllocationInvoiceIDs.contains(invoiceID)
                        || summary.openAmount.isZero
                        || summary.grossAmount.isNegative
                )
                #endif
            }
        }
    }

    /// Excess magnitude when overpaid. Receivables overpay with open < 0;
    /// credit notes overpay with open > 0 — never treat unpaid credit open as excess.
    private func overpaidExcess(for summary: InvoiceSummary) -> Money? {
        guard summary.paymentState == .overpaid, !summary.openAmount.isZero else { return nil }
        let excessRaw = summary.openAmount.rawAmount.hasPrefix("-")
            ? String(summary.openAmount.rawAmount.dropFirst())
            : summary.openAmount.rawAmount
        return Money(rawAmount: excessRaw, currency: summary.openAmount.currency)
    }

    @ViewBuilder
    private var pendingReviewSection: some View {
        let pending = environment.pendingSuggestions(for: invoiceID)
        if !pending.isEmpty {
            Section("Pending review") {
                Text("These matches are still pending confirmation — not settlement truth.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(pending) { suggestion in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "Pending · confidence \(suggestion.confidence)"))
                            .font(.subheadline.weight(.medium))
                        if let amount = suggestion.proposedAmount {
                            Text(maskedAmount(amount))
                                .font(.body.monospacedDigit())
                                .privacySensitive()
                        }
                        Text(String(localized: "Bank \(suggestion.bankTransactionID.rawValue)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }


    @ViewBuilder
    private var localNoteSection: some View {
        Section("Local note draft") {
            TextField("Note (saved locally)", text: $localNoteDraft, axis: .vertical)
                .lineLimit(2...4)
                .disabled(isSavingLocalNote)
                .onChange(of: localNoteDraft) { oldValue, newValue in
                    guard !isSavingLocalNote, oldValue != newValue else { return }
                    localNoteIdempotencyKey = UUID()
                    localNoteOutcome = nil
                }
            if let localNoteOutcome {
                Text(localNoteOutcome.localizedString)
                    .font(.caption)
                    .foregroundStyle(
                        localNoteOutcome == .savedLocally ? Color.secondary : Color.red
                    )
            }
            Button("Save local note") {
                let body = localNoteDraft
                let idempotencyKey = localNoteIdempotencyKey
                localNoteOutcome = nil
                isSavingLocalNote = true
                guard let request = loadState.currentRequest(for: loadID) else {
                    isSavingLocalNote = false
                    return
                }
                Task {
                    guard loadState.accepts(request) else { return }
                    let outcome = await environment.enqueueLocalNote(
                        invoiceID: invoiceID,
                        body: body,
                        idempotencyKey: idempotencyKey
                    )
                    guard loadState.accepts(request) else { return }
                    if outcome == .savedLocally {
                        if localNoteDraft == body {
                            localNoteDraft = ""
                        }
                        localNoteIdempotencyKey = UUID()
                    }
                    localNoteOutcome = outcome
                    isSavingLocalNote = false
                }
            }
            .disabled(
                isSavingLocalNote
                    || localNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            .accessibilityLabel(Text("Save local note"))
            .accessibilityHint(Text("Saves this draft only on this device."))
            .accessibilityIdentifier(A11yID.invoiceDetailSaveLocalNote)
        }
    }

    @ViewBuilder
    private func sourceSection(_ summary: InvoiceSummary) -> some View {
        Section("Source and audit") {
            if let ksef = summary.ksefNumber {
                LabeledContent("KSeF number", value: ksef)
            } else {
                LabeledContent("KSeF number", value: "—")
            }
            LabeledContent("Resource version") {
                Text(summary.resourceVersion).monospaced().font(.caption)
            }
            LabeledContent("Organization") {
                Text(summary.organizationID.rawValue)
                    .font(.caption.monospaced())
                    .lineLimit(1)
            }
            if environment.canExportRawInvoice, !usedOfflineFallback {
                Button {
                    guard let request = loadState.currentRequest(for: loadID) else {
                        return
                    }
                    Task { await downloadSource(request: request) }
                } label: {
                    if isDownloadingSource {
                        Label("Downloading source…", systemImage: "arrow.down.circle")
                    } else {
                        Label("Download source", systemImage: "doc.badge.arrow.down")
                    }
                }
                .disabled(isDownloadingSource)
                .accessibilityLabel(Text(isDownloadingSource ? "Downloading source…" : "Download source"))
                .accessibilityHint(Text("Saves encrypted source on this device."))
                .accessibilityIdentifier(A11yID.invoiceDetailDownloadSource)
                Text("Saved encrypted on this device. Delete when finished; org cache retention may also apply.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let sourceDownloadMessage {
                Text(sourceDownloadMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Load

    private func load() async {
        let request = loadState.start(loadID)
        resetChildActionPresentationState()
        if request.scopeChanged {
            clearOrganizationOwnedViewState()
        }
        isLoading = true
        defer {
            if loadState.accepts(request) {
                isLoading = false
            }
        }
        let result = await environment.loadInvoiceDetail(id: invoiceID)
        guard loadState.accepts(request) else { return }
        detail = result.detail
        usedOfflineFallback = result.usedOfflineFallback
        errorMessage = result.errorMessage
        aiSummary = nil
        aiSummaryError = nil
        await refreshPairExposure(from: result.detail, request: request)
    }

    private func clearOrganizationOwnedViewState() {
        detail = nil
        usedOfflineFallback = false
        errorMessage = nil
        aiSummary = nil
        aiSummaryError = nil
        pendingReverseEvent = nil
        sourceDownloadMessage = nil
        localNoteDraft = ""
        localNoteOutcome = nil
        pairExposure = nil
    }

    /// A refresh creates a new load generation and invalidates every child
    /// action token. Clear their presentation flags at the same boundary so an
    /// expired completion cannot leave an action permanently disabled.
    private func resetChildActionPresentationState() {
        isSummarizing = false
        isDownloadingSource = false
        isSavingLocalNote = false
        isLoadingPairExposure = false
    }

    /// Resolve correction-peer opens from cache or by-id fetch; display-only.
    private func refreshPairExposure(
        from detail: InvoiceDetailDTO?,
        request: OrganizationScopedLoadRequest
    ) async {
        guard loadState.accepts(request) else { return }
        guard let detail else {
            pairExposure = nil
            return
        }
        let peerIDs = CorrectionPairExposure.correctionPeerIDs(
            from: detail.documentRelations
        )
        guard !peerIDs.isEmpty else {
            pairExposure = nil
            return
        }
        isLoadingPairExposure = true
        defer {
            if loadState.accepts(request) {
                isLoadingPairExposure = false
            }
        }
        var peers: [(id: InvoiceID, open: Money)] = []
        for peerID in peerIDs {
            guard loadState.accepts(request) else { return }
            if let cached = environment.cachedInvoice(id: peerID) {
                peers.append((peerID, cached.openAmount))
                continue
            }
            let peer = await environment.loadInvoiceDetail(id: peerID)
            guard loadState.accepts(request) else { return }
            if let open = peer.detail?.summary.openAmount {
                peers.append((peerID, open))
            }
        }
        // Incomplete peer set: show nothing rather than a misleading partial sum.
        guard loadState.accepts(request) else { return }
        guard peers.count == peerIDs.count else {
            pairExposure = nil
            return
        }
        pairExposure = CorrectionPairExposure.make(
            selfID: detail.summary.id,
            selfOpen: detail.summary.openAmount,
            correctionPeers: peers
        )
    }

    private func pairExposureLineLabel(for id: InvoiceID) -> String {
        if id == invoiceID { return String(localized: "This invoice") }
        if let cached = environment.cachedInvoice(id: id) {
            return cached.invoiceNumber
        }
        return id.rawValue
    }

    private func downloadSource(
        request: OrganizationScopedLoadRequest
    ) async {
        guard loadState.accepts(request) else { return }
        isDownloadingSource = true; sourceDownloadMessage = nil
        defer {
            if loadState.accepts(request) {
                isDownloadingSource = false
            }
        }
        do {
            let url = try await environment.downloadInvoiceSource(id: invoiceID)
            guard loadState.accepts(request) else { return }
            let saved = String(localized: "Saved \(url.lastPathComponent)")
            if let notice = environment.localAuthNotice {
                sourceDownloadMessage = "\(notice) \(saved)"
            } else {
                sourceDownloadMessage = saved
            }
        } catch let error as LocalAuthError where loadState.accepts(request) {
            sourceDownloadMessage =
                FinancialActionUserMessage.classify(error).localizedString
        } catch SessionError.notEnrolled where loadState.accepts(request) {
            sourceDownloadMessage = String(localized: "Not enrolled")
        } catch SessionError.sessionRevoked where loadState.accepts(request) {
            sourceDownloadMessage = String(localized: "Session revoked")
        } catch let APIError.problem(problem)
            where problem.requiresSecureWipe && loadState.accepts(request)
        {
            sourceDownloadMessage = String(localized: "Session revoked")
        } catch let APIError.problem(problem)
            where problem.code == "notAuthorized" && loadState.accepts(request)
        {
            sourceDownloadMessage = String(localized: "Capability invoice.export_raw required")
        } catch {
            guard loadState.accepts(request) else { return }
            // Closed catalog fallback keeps transport and server diagnostics internal.
            sourceDownloadMessage = String(localized: "Couldn't download invoice source.")
        }
    }

    private func runAdvisorySummary(
        for summary: InvoiceSummary,
        request: OrganizationScopedLoadRequest
    ) async {
        guard loadState.accepts(request) else { return }
        isSummarizing = true
        aiSummaryError = nil
        defer {
            if loadState.accepts(request) {
                isSummarizing = false
            }
        }
        do {
            let generated = try await environment.summarizeInvoice(summary)
            guard loadState.accepts(request) else { return }
            aiSummary = generated
        } catch {
            guard loadState.accepts(request) else { return }
            aiSummaryError = ContentUserMessage.classify(error).localizedString
        }
    }

    private func directionLabel(_ direction: InvoiceDirection) -> String {
        switch direction {
        case .receivable: String(localized: "Receivable")
        case .payable: String(localized: "Payable")
        case .unknown(let raw): raw
        }
    }

    private func maskedAmount(_ money: Money) -> String {
        PrivacyMasking.amount(money.displayText, enabled: privacyMode)
    }

    private func maskedCounterparty(_ name: String) -> String {
        PrivacyMasking.counterparty(name, enabled: privacyMode)
    }

    private func relatedLabel(for id: InvoiceID) -> String {
        if let cached = environment.cachedInvoice(id: id) {
            return "\(cached.invoiceNumber) · \(maskedCounterparty(cached.counterpartyName))"
        }
        return id.rawValue
    }
}

private struct SettlementRow: View {
    let event: SettlementEventDTO
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    var body: some View {
        let amountText = PrivacyMasking.amount(event.amount.displayText, enabled: privacyMode)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(SettlementKindLabel.display(event.kind))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(amountText)
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
            Text(event.occurredAt)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note = event.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Confirmed settlement")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
