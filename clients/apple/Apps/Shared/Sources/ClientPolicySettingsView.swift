import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFIntelligence

/// Organization client policy (design §6 / OpenAPI ClientPolicy).
/// Editable when `client_policy.manage` is present; otherwise read-only.
struct ClientPolicySettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: ClientPolicyUpdateDTO = .empty
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var didLoad = false

    private var canManage: Bool { environment.canManageClientPolicy }

    var body: some View {
        Form {
            if let loadError {
                Section {
                    Text(loadError).foregroundStyle(.red)
                }
            }

            Section {
                if canManage {
                    Picker("AI policy", selection: aiPolicyBinding) {
                        ForEach(Self.aiPolicyOptions, id: \.self) { value in
                            Text(Self.label(forAIPolicy: value)).tag(value)
                        }
                    }
                    Toggle("Spotlight indexing", isOn: spotlightBinding)
                    Stepper(value: retentionBinding, in: 1...3650) {
                        Text("Cache retention: \(draft.cacheRetentionDays ?? 90) days")
                    }
                    Toggle("Notification preview", isOn: previewBinding)
                    Toggle(
                        "Require Face ID / Touch ID for sensitive actions",
                        isOn: localAuthBinding
                    )
                } else {
                    LabeledContent("AI policy") {
                        Text(Self.label(forAIPolicy: environment.clientPolicy?.aiPolicy ?? "—"))
                    }
                    LabeledContent("Spotlight indexing") {
                        Text(boolLabel(environment.clientPolicy?.spotlightIndexingAllowed))
                    }
                    LabeledContent("Cache retention") {
                        Text(retentionLabel(environment.clientPolicy?.cacheRetentionDays))
                    }
                    LabeledContent("Notification preview") {
                        Text(boolLabel(environment.clientPolicy?.notificationPreviewAllowed))
                    }
                    LabeledContent("Require local auth") {
                        Text(requiredLabel(environment.clientPolicy?.requireLocalAuthForSensitiveActions))
                    }
                    Text("Read-only — requires client_policy.manage.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Organization policy")
            } footer: {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text(
                    "Spotlight indexing is off by default. When enabled, only invoice number, KSeF number, permitted counterparty name, and issue/due dates are indexed — never amounts, bank titles, raw XML, or audit events. Policy is enforced by the server. When require local auth is on, members cannot opt out in Settings. Clients refresh from bootstrap and this screen."
                )
            }

            if canManage {
                Section {
                    Button(
                        isSaving
                            ? String(localized: "Saving…")
                            : String(localized: "Save policy")
                    ) {
                        Task { await save() }
                    }
                    .disabled(isSaving || isLoading)
                    if let saveError {
                        Text(saveError).foregroundStyle(.red).font(.callout)
                    }
                }
            }
        }
        .navigationTitle("Client Policy")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            guard !didLoad else { return }
            didLoad = true
            await reload()
        }
        .refreshable { await reload() }
    }

    private var aiPolicyBinding: Binding<String> {
        Binding(
            get: { draft.aiPolicy ?? "onDeviceOnly" },
            set: { draft.aiPolicy = $0 }
        )
    }

    private var spotlightBinding: Binding<Bool> {
        Binding(
            get: { draft.spotlightIndexingAllowed ?? false },
            set: { draft.spotlightIndexingAllowed = $0 }
        )
    }

    private var previewBinding: Binding<Bool> {
        Binding(
            get: { draft.notificationPreviewAllowed ?? false },
            set: { draft.notificationPreviewAllowed = $0 }
        )
    }

    private var localAuthBinding: Binding<Bool> {
        Binding(
            get: { draft.requireLocalAuthForSensitiveActions ?? true },
            set: { draft.requireLocalAuthForSensitiveActions = $0 }
        )
    }

    private var retentionBinding: Binding<Int> {
        Binding(
            get: { draft.cacheRetentionDays ?? 90 },
            set: { draft.cacheRetentionDays = $0 }
        )
    }

    private func reload() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let policy = try await environment.refreshClientPolicy()
            draft = ClientPolicyUpdateDTO(
                aiPolicy: policy.aiPolicy,
                spotlightIndexingAllowed: policy.spotlightIndexingAllowed ?? false,
                cacheRetentionDays: policy.cacheRetentionDays ?? 90,
                notificationPreviewAllowed: policy.notificationPreviewAllowed ?? false,
                requireLocalAuthForSensitiveActions:
                    policy.requireLocalAuthForSensitiveActions ?? true
            )
        } catch where SettingsUserMessage.isCancellation(error) {
            return
        } catch {
            loadError = SettingsUserMessage.classify(error).localizedString
        }
    }

    private func save() async {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            _ = try await environment.updateClientPolicy(draft)
        } catch where SettingsUserMessage.isCancellation(error) {
            return
        } catch {
            saveError = SettingsUserMessage.classify(error).localizedString
        }
    }

    private static let aiPolicyOptions = [
        "aiDisabled",
        "onDeviceOnly",
        "onDeviceWithDownloadableModels",
        "managedNetworkProviderAllowed",
    ]

    private static func label(forAIPolicy raw: String) -> String {
        switch OrganizationAIPolicy.fromWire(raw) {
        case .aiDisabled: String(localized: "AI disabled")
        case .onDeviceOnly: String(localized: "On-device only")
        case .onDeviceWithDownloadableModels: String(localized: "On-device + downloadable models")
        case .managedNetworkProviderAllowed: String(localized: "Managed network allowed")
        }
    }

    private func boolLabel(_ value: Bool?) -> String {
        switch value {
        case true: String(localized: "Allowed")
        case false: String(localized: "Denied")
        case nil: "—"
        }
    }

    private func requiredLabel(_ value: Bool?) -> String {
        switch value {
        case true: String(localized: "Required (no opt-out)")
        case false: String(localized: "Optional (user may opt out)")
        case nil: "—"
        }
    }

    private func retentionLabel(_ days: Int?) -> String {
        guard let days else { return "—" }
        return String(localized: "\(days) days")
    }
}

private extension ClientPolicyUpdateDTO {
    static let empty = ClientPolicyUpdateDTO(
        aiPolicy: "onDeviceOnly",
        spotlightIndexingAllowed: false,
        cacheRetentionDays: 90,
        notificationPreviewAllowed: false,
        requireLocalAuthForSensitiveActions: true
    )
}
