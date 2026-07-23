import SwiftUI
import UniformTypeIdentifiers
import KSeFAppSupport
import KSeFDomain

/// Upload a bank statement to `POST /v1/bank-imports` (CAMT.053 / MT940 / CSV).
struct BankImportView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isImporterPresented = false
    @State private var isDropTargeted = false
    @State private var localError: String?
    @State private var confirmReverse = false
    @State private var pendingImportOrganizationID: OrganizationID?

    var body: some View {
        Form {
            Section {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text(
                    "Supported formats: CAMT.053 (.xml), MT940 (.sta), CSV (.csv). CSV may need an inline profile on the server."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Section("Import") {
                Button("Choose file…") {
                    guard let organizationID = environment.selectedOrganizationID else {
                        localError = FinancialActionUserMessage.notEnrolled.localizedString
                        return
                    }
                    pendingImportOrganizationID = organizationID
                    isImporterPresented = true
                }
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityLabel(Text("Choose file…"))
                .accessibilityHint(Text("Opens a file picker for CAMT.053, MT940, or CSV."))
                .accessibilityIdentifier(A11yID.bankImportChooseFile)
                #if os(macOS)
                Text("Or drop a statement file onto this window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #endif
            }
            if let result = environment.lastBankImport {
                Section("Last import") {
                    LabeledContent("Status", value: BankImportStatusLabel.display(result.status))
                    LabeledContent(
                        "Format",
                        value: result.formatId.map(BankImportFormatLabel.display) ?? "—"
                    )
                    LabeledContent(
                        "Transactions",
                        value: result.transactionCount.map(String.init) ?? "—"
                    )
                    LabeledContent("SHA-256", value: String(result.sourceSha256.prefix(16)) + "…")
                        .font(.caption.monospaced())
                    if result.status == "committed" {
                        Button("Reverse import", role: .destructive) {
                            confirmReverse = true
                        }
                        .disabled(environment.isReversingBankImport)
                        .accessibilityLabel(Text("Reverse import"))
                        .accessibilityHint(Text("Requires confirmation — reverses settlements from this import."))
                        .accessibilityIdentifier(A11yID.bankImportReverse)
                    }
                }
            }
            if let message = localError ?? environment.bankImportErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Bank Import")
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: AppEnvironment.bankImportContentTypes,
            allowsMultipleSelection: false
        ) { result in
            let organizationID = pendingImportOrganizationID
            pendingImportOrganizationID = nil
            Task {
                await handleImportResult(
                    result,
                    organizationID: organizationID
                )
            }
        }
        .confirmationDialog(
            "Reverse this bank import?",
            isPresented: $confirmReverse,
            titleVisibility: .visible
        ) {
            Button("Reverse import", role: .destructive) {
                Task { await environment.reverseLastBankImport() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Settlements from this import will be reversed and pending suggestions cancelled. Audit history is kept."
            )
        }
        #if os(macOS)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first,
                  let organizationID = environment.selectedOrganizationID
            else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    await importFile(
                        at: url,
                        organizationID: organizationID
                    )
                }
            }
            return true
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        #endif
        .onChange(of: environment.selectedOrganizationID) { _, _ in
            localError = nil
            pendingImportOrganizationID = nil
            isImporterPresented = false
            confirmReverse = false
        }
    }

    private func handleImportResult(
        _ result: Result<[URL], Error>,
        organizationID: OrganizationID?
    ) async {
        guard let organizationID,
              environment.selectedOrganizationID == organizationID
        else { return }
        switch result {
        case .failure(let error):
            guard !FinancialActionUserMessage.isCancellation(error) else { return }
            localError = FinancialActionUserMessage.classify(error).localizedString
        case .success(let urls):
            guard let url = urls.first else { return }
            await importFile(at: url, organizationID: organizationID)
        }
    }

    private func importFile(
        at url: URL,
        organizationID: OrganizationID
    ) async {
        guard environment.selectedOrganizationID == organizationID else { return }
        localError = nil
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            guard environment.selectedOrganizationID == organizationID else { return }
            let hint = AppEnvironment.formatHint(forFileName: url.lastPathComponent)
            await environment.importBankStatement(
                data: data,
                formatHint: hint,
                organizationID: organizationID
            )
        } catch {
            guard environment.selectedOrganizationID == organizationID,
                  !FinancialActionUserMessage.isCancellation(error)
            else { return }
            localError = FinancialActionUserMessage.classify(error).localizedString
        }
    }
}
