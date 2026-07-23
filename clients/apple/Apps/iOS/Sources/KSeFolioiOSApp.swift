import AppIntents
import SwiftUI
import KSeFAppSupport
import KSeFDomain
import KSeFSync

@main
struct KSeFolioiOSApp: App {
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate
    @State private var environment = AppEnvironment()

    init() {
        KSeFolioShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(environment)
                .ksefPrivacySwitcherObscure()
                .task {
                    AppDependencyManager.shared.add { [environment] in environment }
                    PushRegistrationController.shared.environment = environment
                    PushRegistrationController.shared.start()
                    BGAppRefreshController.shared.environment = environment
                    BGAppRefreshController.shared.start()
                }
                .onOpenURL { url in
                    environment.handleDeepLink(url)
                }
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
            NavigationStack {
                EnrollmentView()
            }
        case .syncing, .ready, .failed:
            RootTabView()
                .task { await environment.synchronize() }
        }
    }
}

private enum MoreRoute: Hashable {
    case operations
    case bankTransactions
    case bankTransaction(BankTransactionID)
    case reports
}

/// The four iPhone tabs from the design, section 7.
struct RootTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selectedTab: TabID = .overview
    @State private var invoicePath = NavigationPath()
    @State private var reviewPath = NavigationPath()
    @State private var morePath = NavigationPath()

    private enum TabID: Hashable {
        case overview, invoices, review, more
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Overview", systemImage: "chart.pie", value: .overview) {
                NavigationStack {
                    OverviewView()
                }
            }
            .accessibilityIdentifier(A11yID.tabOverview)
            Tab("Invoices", systemImage: "doc.text", value: .invoices) {
                NavigationStack(path: $invoicePath) {
                    InvoiceListView()
                        .navigationDestination(for: InvoiceID.self) { id in
                            if let invoice = environment.invoice(id: id) {
                                InvoiceDetailView(invoice: invoice)
                            } else {
                                ContentUnavailableView(
                                    "Invoice unavailable",
                                    systemImage: "doc.text.magnifyingglass",
                                    description: Text("Synchronize and try again.")
                                )
                            }
                        }
                }
            }
            .accessibilityIdentifier(A11yID.tabInvoices)
            Tab("Review", systemImage: "checkmark.circle", value: .review) {
                NavigationStack(path: $reviewPath) {
                    ReconciliationInboxView()
                        .navigationDestination(for: SuggestionID.self) { id in
                            ReconciliationDetailView(suggestionID: id)
                        }
                }
            }
            .badge(environment.pendingMutationCount)
            .accessibilityIdentifier(A11yID.tabReview)
            Tab("More", systemImage: "ellipsis", value: .more) {
                NavigationStack(path: $morePath) {
                    MoreMenuView()
                        .navigationDestination(for: MoreRoute.self) { route in
                            switch route {
                            case .operations:
                                OperationsView()
                            case .bankTransactions:
                                BankTransactionsView()
                            case .bankTransaction(let id):
                                if let tx = environment.bankTransaction(id: id) {
                                    SplitAllocationEditorView(transaction: tx)
                                } else {
                                    ContentUnavailableView(
                                        "Bank transaction unavailable",
                                        systemImage: "building.columns",
                                        description: Text("Synchronize and try again.")
                                    )
                                }
                            case .reports:
                                ReportsView()
                            }
                        }
                }
            }
            .accessibilityIdentifier(A11yID.tabMore)
        }
        .onChange(of: environment.pendingCommand) { _, command in
            guard let command else { return }
            handle(command)
        }
    }

    private func handle(_ command: AppCommand) {
        switch command {
        case .openOverview:
            selectedTab = .overview
        case .openInvoice(let id):
            selectedTab = .invoices
            invoicePath.append(id)
        case .openReconciliationInbox:
            selectedTab = .review
        case .openReconciliationSuggestion(let id):
            selectedTab = .review
            reviewPath.append(id)
        case .openBankTransactions:
            selectedTab = .more
            morePath.append(MoreRoute.bankTransactions)
        case .openBankTransaction(let id):
            selectedTab = .more
            morePath.append(MoreRoute.bankTransaction(id))
        case .openSyncHealth:
            selectedTab = .more
            morePath.append(MoreRoute.operations)
        case .openNotification:
            // Detail fetch runs in AppEnvironment; land on Operations for context.
            selectedTab = .more
            morePath.append(MoreRoute.operations)
        case .findInvoices, .showOverdueSummary, .focusInvoiceSearch:
            selectedTab = .invoices
        case .refreshOrganization:
            Task { await environment.synchronize() }
        }
        environment.acknowledgeCommand(command)
    }
}

struct MoreMenuView: View {
    var body: some View {
        List {
            NavigationLink("Organizations") {
                OrganizationPickerView()
            }
            NavigationLink("Settings") {
                SettingsRootView()
            }
            NavigationLink("Reports", value: MoreRoute.reports)
            NavigationLink("Bank Import") {
                BankImportView()
            }
            NavigationLink("Bank Transactions", value: MoreRoute.bankTransactions)
            NavigationLink("Operations", value: MoreRoute.operations)
            Section {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text("KSeFolio is an independent open-source project and is not affiliated with or endorsed by the Polish Ministry of Finance or the National Revenue Administration.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("More")
    }
}

struct PlaceholderScreen: View {
    let title: String
    let detail: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                title,
                systemImage: "hammer",
                description: Text(detail)
            )
            .navigationTitle(title)
        }
    }
}

#Preview {
    RootView()
        .environment(AppEnvironment(secureStore: InMemorySecureStore()))
}
