import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFDomain

/// Overview cards from the authoritative `GET /v1/dashboard` payload.
/// Drill-downs use the optional callbacks on macOS (sidebar selection) and
/// `NavigationLink` destinations when embedded in a `NavigationStack` (iPhone).
struct OverviewView: View {
    @Environment(AppEnvironment.self) private var environment
    var onShowInvoices: (() -> Void)?
    var onShowReview: (() -> Void)?

    var body: some View {
        List {
            if !environment.organizations.isEmpty {
                Section("Organization") {
                    if let selected = environment.selectedOrganization {
                        LabeledContent("Active") {
                            Text(environment.organizationDisplayName(selected))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if environment.organizations.count > 1 {
                        if onShowInvoices != nil || onShowReview != nil {
                            // macOS Overview uses callbacks for sibling navigation;
                            // org switch stays inline via Menu.
                            Menu("Switch organization") {
                                ForEach(environment.organizations, id: \.id) { organization in
                                    Button(environment.organizationDisplayName(organization)) {
                                        Task {
                                            await environment.selectOrganization(
                                                OrganizationID(rawValue: organization.id)
                                            )
                                        }
                                    }
                                }
                            }
                            .accessibilityLabel(Text("Switch organization"))
                            .accessibilityHint(Text("Changes the active organization for dashboard and lists."))
                            .accessibilityIdentifier(A11yID.overviewSwitchOrganization)
                        } else {
                            NavigationLink {
                                OrganizationPickerView()
                            } label: {
                                Label("Switch organization", systemImage: "building.2")
                            }
                            .accessibilityLabel(Text("Switch organization"))
                            .accessibilityHint(Text("Opens the organization picker for this device."))
                            .accessibilityIdentifier(A11yID.overviewSwitchOrganization)
                        }
                    }
                }
            }

            if let message = environment.dashboardErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }

            if let dashboard = environment.dashboard {
                Section("Receivables") {
                    OverviewAmountRow(
                        title: String(localized: "Open"),
                        amount: dashboard.receivablesTotal,
                        systemImage: "arrow.down.circle"
                    )
                    OverviewAmountRow(
                        title: String(localized: "Overdue"),
                        amount: dashboard.receivablesOverdueTotal,
                        systemImage: "exclamationmark.circle",
                        emphasize: !dashboard.receivablesOverdueTotal.isZero
                    )
                    overviewLink(String(localized: "View invoices"), systemImage: "doc.text") {
                        onShowInvoices?()
                    } destination: {
                        InvoiceListView(direction: .receivable)
                    }
                }

                Section("Payables") {
                    OverviewAmountRow(
                        title: String(localized: "Open"),
                        amount: dashboard.payablesTotal,
                        systemImage: "arrow.up.circle"
                    )
                    OverviewAmountRow(
                        title: String(
                            localized: "Due within \(dashboard.dueSoonDays) days",
                            comment: "Payables due-soon row; PL: Do zapłaty w ciągu %lld dni"
                        ),
                        amount: dashboard.payablesDueSoonTotal,
                        systemImage: "calendar",
                        emphasize: !dashboard.payablesDueSoonTotal.isZero
                    )
                    overviewLink(String(localized: "View invoices"), systemImage: "doc.text") {
                        onShowInvoices?()
                    } destination: {
                        InvoiceListView(direction: .payable)
                    }
                }

                Section("Review") {
                    LabeledContent("Pending suggestions") {
                        Text("\(dashboard.reconciliationPendingCount)")
                            .font(.body.monospacedDigit())
                    }
                    OverviewAmountRow(
                        title: String(localized: "Unmatched bank value"),
                        amount: dashboard.unmatchedBankTransactionTotal,
                        systemImage: "building.columns"
                    )
                    overviewLink(String(localized: "Open review"), systemImage: "checkmark.circle") {
                        onShowReview?()
                    } destination: {
                        ReconciliationInboxView()
                    }
                }

                Section("Sync freshness") {
                    FreshnessRow(title: String(localized: "KSeF"), freshness: dashboard.ksefSync)
                    FreshnessRow(title: String(localized: "Bank import"), freshness: dashboard.bankImport)
                    if let cursor = environment.lastCursor {
                        LabeledContent("Change cursor") {
                            Text(cursor).monospaced().font(.caption)
                        }
                    }
                }
            } else if environment.dashboardErrorMessage == nil {
                ContentUnavailableView(
                    "Overview",
                    systemImage: "chart.pie",
                    description: Text("Synchronize to load dashboard projections.")
                )
            }
        }
        .refreshable {
            await environment.refreshDashboard()
        }
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await environment.refreshDashboard() }
            }
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(Text("Refresh overview"))
            .accessibilityHint(Text("Reloads dashboard receivables, payables, and sync freshness from the server."))
            .accessibilityIdentifier(A11yID.overviewRefresh)
        }
        .navigationTitle("Overview")
        .ksefDynamicTypeFriendly()
        .task {
            if environment.dashboard == nil {
                await environment.refreshDashboard()
            }
        }
    }

    @ViewBuilder
    private func overviewLink<Destination: View>(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if onShowInvoices != nil || onShowReview != nil {
            Button {
                action()
            } label: {
                Label(title, systemImage: systemImage)
            }
        } else {
            NavigationLink {
                destination()
            } label: {
                Label(title, systemImage: systemImage)
            }
        }
    }
}

private struct OverviewAmountRow: View {
    let title: String
    let amount: Money
    let systemImage: String
    var emphasize: Bool = false
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    var body: some View {
        let amountText = PrivacyMasking.amount(amount.displayText, enabled: privacyMode)
        LabeledContent {
            Text(amountText)
                .font(.body)
                .ksefMoneyLabel()
                .foregroundStyle(emphasize && !privacyMode ? Color.orange : Color.primary)
                .privacySensitive()
        } label: {
            Label(title, systemImage: systemImage)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(amountText)")
    }
}

private struct FreshnessRow: View {
    let title: String
    let freshness: SyncFreshnessDTO

    var body: some View {
        let valueText: String = {
            if !freshness.isUnknown, let at = freshness.lastSuccessAt {
                return at
            }
            return SyncFreshnessStatusLabel.display(freshness.status)
        }()
        LabeledContent {
            if !freshness.isUnknown, let at = freshness.lastSuccessAt {
                Text(at)
                    .font(.caption.monospaced())
                    .lineLimit(1)
            } else {
                Text(SyncFreshnessStatusLabel.display(freshness.status))
                    .foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(valueText)")
    }
}
