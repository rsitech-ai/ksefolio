import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Cached invoices from the encrypted local store, with a sync status line.
/// Natural-language search prefers the intelligence coordinator (Foundation
/// Models when policy + availability allow, else deterministic). Output is
/// always a typed filter shown as chips — never SQL.
struct InvoiceListView: View {
    @Environment(AppEnvironment.self) private var environment
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @State private var focusedInvoiceID: InvoiceID?
    #endif
    /// When set, only that direction is listed (Receivables / Payables).
    var direction: InvoiceDirection? = nil

    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var isInterpreting = false
    @State private var interpretError: String?

    private var invoices: [InvoiceSummary] {
        environment.filteredInvoices(direction: direction)
    }

    private var filter: InvoiceFilter {
        environment.activeInvoiceFilter
    }

    var body: some View {
        invoiceList
        .overlay {
            if invoices.isEmpty {
                if searchText.isEmpty && filter.isEmpty {
                    ContentUnavailableView(
                        "No invoices yet",
                        systemImage: "doc.text",
                        description: Text("Synchronize to pull cached invoices from the server.")
                    )
                } else {
                    ContentUnavailableView(
                        "No matching invoices",
                        systemImage: "doc.text",
                        description: Text("Adjust or clear the filter chips.")
                    )
                }
            }
        }
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            prompt: "Search invoices…"
        )
        .accessibilityIdentifier(A11yID.invoicesSearch)
        .onChange(of: environment.shouldPresentInvoiceSearch) { _, present in
            guard present else { return }
            isSearchPresented = true
            environment.consumeInvoiceSearchPresentation()
        }
        .onAppear {
            if environment.shouldPresentInvoiceSearch {
                isSearchPresented = true
                environment.consumeInvoiceSearchPresentation()
            }
        }
        .onSubmit(of: .search) {
            Task { await runSearch() }
        }
        .refreshable {
            await environment.synchronize()
        }
        .toolbar {
            Button("Synchronize", systemImage: "arrow.clockwise") {
                Task { await environment.synchronize() }
            }
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(Text("Synchronize invoices"))
            .accessibilityIdentifier(A11yID.invoicesSynchronize)
            if !filter.isEmpty {
                Button("Clear Filters", systemImage: "xmark.circle") {
                    environment.activeInvoiceFilter = InvoiceFilter()
                    searchText = ""
                }
                .accessibilityLabel(Text("Clear invoice filters"))
                .accessibilityIdentifier(A11yID.invoicesClearFilters)
            }
            if !environment.knownDocumentRelationInvoiceIDs.isEmpty {
                Button("Linked", systemImage: "link") {
                    var next = environment.activeInvoiceFilter
                    next.involvedInDocumentRelations = true
                    environment.activeInvoiceFilter = next
                }
                .help("Show invoices involved in opened correction/related links")
                .accessibilityLabel(Text("Show linked invoices"))
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let interpretError {
                    Text(interpretError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.top, 4)
                }
                if isInterpreting {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 4)
                }
                SyncStatusLine()
            }
        }
        .navigationTitle(title)
        .ksefDynamicTypeFriendly()
    }

    private var title: String {
        switch direction {
        case .receivable: String(localized: "Receivables")
        case .payable: String(localized: "Payables")
        case .unknown, nil: String(localized: "Invoices")
        }
    }

    @ViewBuilder
    private var invoiceList: some View {
        #if os(macOS)
        List(selection: $focusedInvoiceID) {
            invoiceListContent
        }
        .focusedValue(\.selectedInvoiceID, focusedInvoiceID)
        #else
        List {
            invoiceListContent
        }
        #endif
    }

    @ViewBuilder
    private var invoiceListContent: some View {
        if !filter.chips.isEmpty {
            Section {
                FilterChipsBar(
                    filter: filter,
                    onClear: { chip in
                        var next = environment.activeInvoiceFilter
                        next.clear(chip)
                        environment.activeInvoiceFilter = next
                    },
                    onClearAll: {
                        environment.activeInvoiceFilter = InvoiceFilter()
                        searchText = ""
                    }
                )
            }
        }

        ForEach(invoices) { invoice in
            NavigationLink {
                InvoiceDetailView(invoice: invoice)
            } label: {
                InvoiceRow(invoice: invoice)
            }
            #if os(macOS)
            .tag(Optional(invoice.id))
            .contextMenu {
                Button("Open in New Window") {
                    openWindow(id: MacSceneID.invoiceDetail.rawValue, value: invoice.id)
                }
            }
            #endif
        }
    }

    private func runSearch() async {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            environment.activeInvoiceFilter = InvoiceFilter()
            interpretError = nil
            return
        }
        isInterpreting = true
        interpretError = nil
        defer { isInterpreting = false }
        do {
            let result = try await environment.interpretSearch(trimmed)
            environment.activeInvoiceFilter = result.filter
        } catch {
            interpretError = ContentUserMessage.classify(error).localizedString
        }
    }
}

/// Editable / clearable filter chips, including unsupported clauses.
struct FilterChipsBar: View {
    let filter: InvoiceFilter
    var onClear: (InvoiceFilter.Chip) -> Void
    var onClearAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowChipWrap(chips: filter.chips, onClear: onClear)
            if filter.chips.contains(where: { $0.field == .unsupported }) {
                Text("Unsupported clauses are shown only — they never become SQL or API filters.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button("Clear all", action: onClearAll)
                .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

/// Simple wrapping chip row without a layout dependency.
struct FlowChipWrap: View {
    let chips: [InvoiceFilter.Chip]
    var onClear: (InvoiceFilter.Chip) -> Void

    var body: some View {
        // ponytail: LazyVGrid wrap; custom FlowLayout when density matters.
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 120), spacing: 6)],
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(chips) { chip in
                Button {
                    onClear(chip)
                } label: {
                    HStack(spacing: 4) {
                        Text(chip.label)
                            .lineLimit(1)
                        Image(systemName: "xmark.circle.fill")
                            .imageScale(.small)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        chip.field == .unsupported
                            ? Color.orange.opacity(0.18)
                            : Color.secondary.opacity(0.12),
                        in: .capsule
                    )
                    .foregroundStyle(chip.field == .unsupported ? .orange : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear \(chip.label)"))
            }
        }
    }
}

/// State + last committed change-feed cursor, always visible under the list.
struct SyncStatusLine: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        HStack(spacing: 6) {
            switch environment.state {
            case .unenrolled:
                Label("Not enrolled", systemImage: "person.crop.circle.badge.questionmark")
            case .syncing:
                ProgressView().controlSize(.small)
                Text("Syncing…")
            case .ready:
                if environment.isLiveSyncDegraded {
                    Label("Polling for updates", systemImage: "antenna.radiowaves.left.and.right.slash")
                        .foregroundStyle(.orange)
                } else {
                    Label("Up to date", systemImage: "checkmark.circle")
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            Spacer()
            if let cursor = environment.lastCursor {
                Text("cursor \(cursor)")
                    .monospaced()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct InvoiceRow: View {
    let invoice: InvoiceSummary
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    var body: some View {
        let amountText = PrivacyMasking.amount(invoice.grossAmount.displayText, enabled: privacyMode)
        let counterparty = PrivacyMasking.counterparty(invoice.counterpartyName, enabled: privacyMode)
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(counterparty)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .privacySensitive()
                Text(invoice.invoiceNumber)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(amountText)
                    .font(.body)
                    .ksefMoneyLabel()
                    .privacySensitive()
                PaymentStateBadge(state: invoice.paymentState)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(counterparty), \(invoice.invoiceNumber), \(amountText), \(PaymentStateBadge.label(for: invoice.paymentState))")
    }
}

struct PaymentStateBadge: View {
    let state: PaymentState

    var body: some View {
        Text(Self.label(for: state))
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }

    static func label(for state: PaymentState) -> String {
        switch state {
        case .unverified: String(localized: "Unverified")
        case .unpaid: String(localized: "Unpaid")
        case .partiallyPaid: String(localized: "Partially paid")
        case .paid: String(localized: "Paid")
        case .overpaid: String(localized: "Overpaid")
        case .unknown(let rawValue): rawValue
        }
    }

    private var color: Color {
        switch state {
        case .unverified: .gray
        case .unpaid: .orange
        case .partiallyPaid: .blue
        case .paid: .green
        case .overpaid: .purple
        case .unknown: .gray
        }
    }
}

extension Money {
    /// Currency-formatted display. Formats the exact `Decimal`; `Double` is
    /// never involved.
    var displayText: String {
        decimalValue.formatted(.currency(code: currency.rawValue))
    }
}
