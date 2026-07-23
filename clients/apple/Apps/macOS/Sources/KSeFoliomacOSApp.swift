import AppIntents
import SwiftUI
import KSeFAppSupport
import KSeFDomain
import KSeFSync

@main
struct KSeFoliomacOSApp: App {
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        KSeFolioShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        // One AppEnvironment instance is injected into every scene so all
        // windows observe the same LocalStore-backed record versions and
        // pending mutation sets (design §8.9).
        // Brand product name — identical EN/PL; not a catalog critical key.
        WindowGroup("KSeFolio", id: MacSceneID.main.rawValue) {
            RootView()
                .environment(environment)
                .task {
                    AppDependencyManager.shared.add { [environment] in environment }
                    MacRefreshCoordinator.shared.environment = environment
                    MacRefreshCoordinator.shared.start()
                }
                .onOpenURL { url in
                    environment.handleDeepLink(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        MacRefreshCoordinator.shared.applicationBecameActive()
                    }
                }
        }
        .commands {
            CommandGroup(after: .sidebar) {
                Button("Search Invoices…") {
                    environment.enqueue(.focusInvoiceSearch)
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Refresh Organization") {
                    environment.enqueue(.refreshOrganization)
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Reconciliation Inbox") {
                    environment.enqueue(.openReconciliationInbox)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            MacWindowCommands()
            CommandGroup(after: .help) {
                // Shortcut list lives in Settings (Privacy / Keyboard shortcuts).
                SettingsLink {
                    Text("Keyboard Shortcuts…")
                }
            }
        }

        // Mac window scene titles (design §8.1 / §8.9): Text → LocalizedStringKey
        // so Window menu / default titles resolve Invoice / Reconciliation EN+PL.
        WindowGroup(Text("Invoice"), id: MacSceneID.invoiceDetail.rawValue, for: InvoiceID.self) { $invoiceID in
            if let invoiceID {
                InvoiceDetailWindow(invoiceID: invoiceID)
                    .environment(environment)
            }
        }

        WindowGroup(
            Text("Reconciliation"),
            id: MacSceneID.reconciliationDetail.rawValue,
            for: SuggestionID.self
        ) { $suggestionID in
            if let suggestionID {
                ReconciliationDetailWindow(suggestionID: suggestionID)
                    .environment(environment)
            }
        }

        Settings {
            NavigationStack {
                SettingsRootView()
                    .frame(minWidth: 480, minHeight: 360)
            }
            .environment(environment)
        }
    }
}

struct KSeFolioAppIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [KSeFAppIntentsPackage.self]
    }
}

struct RootView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        switch environment.state {
        case .unenrolled:
            EnrollmentView()
                .padding()
                .frame(minWidth: 480, minHeight: 360)
        case .syncing, .ready, .failed:
            MainWindow()
                .task { await environment.synchronize() }
        }
    }
}

/// The sidebar structure from the design, section 7.
struct MainWindow: View {
    enum Destination: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case receivables = "Receivables"
        case payables = "Payables"
        case allInvoices = "All Invoices"
        case reconciliationInbox = "Reconciliation Inbox"
        case bankTransactions = "Bank Transactions"
        case imports = "Imports"
        case reports = "Reports"
        case syncHealth = "Sync Health"
        case auditLog = "Audit Log"
        case organizations = "Organizations"

        var id: String { rawValue }

        /// Catalog key (EN source); `rawValue` stays stable for selection identity.
        var titleKey: LocalizedStringKey {
            switch self {
            case .overview: "Overview"
            case .receivables: "Receivables"
            case .payables: "Payables"
            case .allInvoices: "All Invoices"
            case .reconciliationInbox: "Reconciliation Inbox"
            case .bankTransactions: "Bank Transactions"
            case .imports: "Imports"
            case .reports: "Reports"
            case .syncHealth: "Sync Health"
            case .auditLog: "Audit Log"
            case .organizations: "Organizations"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Destination? = .overview
    @State private var invoicePath = NavigationPath()
    @State private var bankPath = NavigationPath()

    var body: some View {
        NavigationSplitView {
            List(Destination.allCases, selection: $selection) { destination in
                HStack {
                    Text(destination.titleKey)
                    Spacer()
                    if destination == .reconciliationInbox,
                       environment.pendingMutationCount > 0
                    {
                        Text("\(environment.pendingMutationCount)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.red.opacity(0.85), in: Capsule())
                            .foregroundStyle(.white)
                            .accessibilityLabel(
                                "\(environment.pendingMutationCount) pending mutations"
                            )
                    }
                }
                .tag(destination)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            switch selection {
            case .overview:
                OverviewView(
                    onShowInvoices: { selection = .allInvoices },
                    onShowReview: { selection = .reconciliationInbox }
                )
                .padding()
            case .allInvoices:
                NavigationStack(path: $invoicePath) {
                    InvoiceListView()
                        .navigationDestination(for: InvoiceID.self) { id in
                            if let invoice = environment.invoice(id: id) {
                                InvoiceDetailView(invoice: invoice)
                            } else {
                                ContentUnavailableView(
                                    "Invoice unavailable",
                                    systemImage: "doc.text.magnifyingglass"
                                )
                            }
                        }
                }
            case .receivables:
                NavigationStack {
                    InvoiceListView(direction: .receivable)
                }
            case .payables:
                NavigationStack {
                    InvoiceListView(direction: .payable)
                }
            case .reconciliationInbox:
                ReconciliationInboxView()
            case .imports:
                BankImportView()
                    .padding()
            case .organizations:
                OrganizationPickerView()
                    .padding()
            case .syncHealth, .auditLog:
                OperationsView()
            case .bankTransactions:
                NavigationStack(path: $bankPath) {
                    BankTransactionsView()
                        .navigationDestination(for: BankTransactionID.self) { id in
                            if let tx = environment.bankTransaction(id: id) {
                                SplitAllocationEditorView(transaction: tx)
                            } else {
                                ContentUnavailableView(
                                    "Bank transaction unavailable",
                                    systemImage: "building.columns"
                                )
                            }
                        }
                }
            case .reports:
                NavigationStack {
                    ReportsView()
                }
            case nil:
                ContentUnavailableView(
                    "KSeFolio",
                    systemImage: "hammer",
                    description: Text("Select a sidebar item.")
                )
            }
        }
        .onChange(of: environment.pendingCommand) { _, command in
            guard let command else { return }
            handle(command)
        }
    }

    private func handle(_ command: AppCommand) {
        switch command {
        case .openOverview:
            selection = .overview
        case .openInvoice(let id):
            selection = .allInvoices
            invoicePath.append(id)
        case .openReconciliationInbox:
            selection = .reconciliationInbox
        case .openReconciliationSuggestion(let id):
            selection = .reconciliationInbox
            openWindow(id: MacSceneID.reconciliationDetail.rawValue, value: id)
        case .openBankTransactions:
            selection = .bankTransactions
        case .openBankTransaction(let id):
            selection = .bankTransactions
            bankPath.append(id)
        case .openSyncHealth:
            selection = .syncHealth
        case .openNotification:
            selection = .auditLog
        case .findInvoices, .showOverdueSummary, .focusInvoiceSearch:
            selection = .allInvoices
        case .refreshOrganization:
            Task { await environment.synchronize() }
        }
        environment.acknowledgeCommand(command)
    }
}

#Preview {
    RootView()
        .environment(AppEnvironment(secureStore: InMemorySecureStore()))
}
