import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFDomain
import KSeFIntelligence

/// Shared settings surface: org policy, privacy, support bundle, disclaimer.
struct SettingsRootView: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false
    /// Opt-out storage; missing key ⇒ require local auth (default on).
    @AppStorage(LocalAuthPreference.skipDefaultsKey) private var skipLocalAuth = false
    @State private var confirmExport = false
    @State private var confirmDeletion = false
    @State private var privacyMessage: String?
    @State private var privacyBusy = false

    var body: some View {
        List {
            Section("Organization") {
                NavigationLink("Client policy") {
                    ClientPolicySettingsView()
                }
                NavigationLink("Members") {
                    OrganizationMembersView()
                }
                NavigationLink("KSeF connections") {
                    KSeFConnectionsView()
                }
            }
            Section {
                Toggle("Privacy mode", isOn: $privacyMode)
                    .accessibilityLabel(Text("Privacy mode"))
                    .accessibilityHint(Text("Masks amounts and counterparties on lists and detail; obscures the iPhone app switcher snapshot."))
                    .accessibilityIdentifier(A11yID.settingsPrivacyMode)
                    .onChange(of: privacyMode) { _, _ in
                        environment.republishWidgetSnapshot()
                    }
                Toggle(
                    "Require Face ID / Touch ID for sensitive actions",
                    isOn: Binding(
                        get: {
                            if environment.forcesLocalAuthForSensitiveActions {
                                return true
                            }
                            return !skipLocalAuth
                        },
                        set: { newValue in
                            guard !environment.forcesLocalAuthForSensitiveActions else { return }
                            skipLocalAuth = !newValue
                        }
                    )
                )
                .disabled(environment.forcesLocalAuthForSensitiveActions)
                .accessibilityLabel(Text("Require Face ID / Touch ID for sensitive actions"))
                .accessibilityHint(Text("Gates confirm, settlements, export, deletion, and raw XML with local unlock only."))
                .accessibilityIdentifier(A11yID.settingsRequireLocalAuth)
                Toggle(
                    "Advisory anomaly indicators",
                    isOn: Binding(
                        get: { environment.intelligenceUserSettings.anomalyIndicatorsEnabled },
                        set: { environment.intelligenceUserSettings.anomalyIndicatorsEnabled = $0 }
                    )
                )
                .disabled(!environment.intelligenceUserSettings.intelligenceEnabled
                    || environment.organizationAIPolicy == .aiDisabled)
                .accessibilityLabel(Text("Advisory anomaly indicators"))
                .accessibilityHint(Text("Shows rule-based Review badges only; never blocks confirm or changes amounts."))
                .accessibilityIdentifier(A11yID.settingsAnomalyIndicators)
                Button("Export organization data…") {
                    confirmExport = true
                }
                .disabled(privacyBusy || environment.selectedOrganizationID == nil)
                .accessibilityLabel(Text("Export organization data"))
                .accessibilityHint(Text("Opens a confirmation, then queues an async export of invoice summaries and settlements."))
                .accessibilityIdentifier(A11yID.settingsExport)
                Button("Request account deletion…", role: .destructive) {
                    confirmDeletion = true
                }
                .disabled(privacyBusy)
                .accessibilityLabel(Text("Request account deletion"))
                .accessibilityHint(Text("Opens a confirmation, then clears device sessions and queues operator review under legal hold."))
                .accessibilityIdentifier(A11yID.settingsDeletion)
                if let privacyMessage {
                    Text(privacyMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let notice = environment.localAuthNotice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Privacy")
            } footer: {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text("Privacy mode masks amounts and counterparties on Overview, invoice lists, invoice detail, bank transactions, reports, Review, and widgets, and obscures the iPhone app switcher snapshot. Face ID / Touch ID (with device passcode fallback) gates confirm/reject, settlements, import reverse, organization export, deletion, and raw XML download — local unlock only, never server login. Organization policy can require this gate (Settings opt-out disabled); when policy allows opt-out, this toggle applies. On Simulator the gate is skipped with a notice. Advisory anomaly indicators are rule-based badges on Review only; they never block confirm, change amounts, or mutate settlements. Org AI-disabled or master intelligence off wins over this toggle. Export produces invoice summaries and settlements for your organization. Deletion clears your sessions and tokens; organization financial records stay under legal hold until an operator completes review.")
            }
            #if os(macOS)
            Section {
                LabeledContent("Search invoices", value: "⌘K")
                LabeledContent("Refresh organization", value: "⌘R")
                LabeledContent("Reconciliation inbox", value: "⇧⌘R")
                LabeledContent("Open selected invoice in new window", value: "⌥⌘I")
            } header: {
                Text("Keyboard shortcuts")
            } footer: {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text("Shortcuts avoid common system conflicts where practical. ⌘R refreshes the organization; focused toolbars may also refresh the current screen. Invoice and reconciliation detail windows share the same local record versions and pending mutation state.")
            }
            #endif
            Section("Diagnostics") {
                NavigationLink("Support bundle") {
                    SupportBundleReviewView()
                }
            }
            Section {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text("KSeFolio is an independent open-source project and is not affiliated with or endorsed by the Polish Ministry of Finance or the National Revenue Administration.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .ksefDynamicTypeFriendly()
        .confirmationDialog(
            "Export organization data?",
            isPresented: $confirmExport,
            titleVisibility: .visible
        ) {
            Button("Start export") {
                Task { await runExport() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Creates an async export of invoice summaries and settlements. Raw XML is not included unless you separately use an owner raw export."
            )
        }
        .confirmationDialog(
            "Request account deletion?",
            isPresented: $confirmDeletion,
            titleVisibility: .visible
        ) {
            Button("Request deletion", role: .destructive) {
                Task { await runDeletion() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This clears your device sessions and tokens and queues operator review. Organization invoices, settlements, and audit history are retained under legal hold and are not erased by this request."
            )
        }
    }

    @MainActor
    private func runExport() async {
        privacyBusy = true
        privacyMessage = nil
        defer { privacyBusy = false }
        do {
            let export = try await environment.requestOrganizationExport(includeRaw: false)
            privacyMessage = String(
                localized: "Export \(ExportStatusLabel.display(export.status)) — id \(export.id)."
            )
        } catch where SettingsUserMessage.isCancellation(error) {
            return
        } catch {
            privacyMessage = SettingsUserMessage.classify(error).localizedString
        }
    }

    @MainActor
    private func runDeletion() async {
        privacyBusy = true
        privacyMessage = nil
        defer { privacyBusy = false }
        do {
            let result = try await environment.requestAccountDeletion()
            // Status is closed via DeletionStatusLabel; legalHoldNote stays server free-form.
            var message = String(
                localized: "Deletion \(DeletionStatusLabel.display(result.status)) — id \(result.id)."
            )
            if !result.legalHoldNote.isEmpty {
                message += " \(result.legalHoldNote)"
            }
            privacyMessage = message
        } catch where SettingsUserMessage.isCancellation(error) {
            return
        } catch {
            privacyMessage = SettingsUserMessage.classify(error).localizedString
        }
    }
}
