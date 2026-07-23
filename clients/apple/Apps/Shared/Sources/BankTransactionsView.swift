import SwiftUI
import KSeFAppSupport
import KSeFDomain

struct BankTransactionsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var classifyTarget: BankTransactionSummary?
    @State private var classifyDraft = ClassifyBankTransactionDraft()

    var body: some View {
        List {
            if let message = environment.bankTransactionsErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                }
            }
            if let message = environment.classifyBankErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                }
            }
            if environment.bankTransactions.isEmpty {
                ContentUnavailableView("No bank transactions", systemImage: "building.columns",
                    description: Text("Import a statement or synchronize to load transactions."))
            } else {
                ForEach(environment.bankTransactions) { tx in
                    NavigationLink { SplitAllocationEditorView(transaction: tx) } label: {
                        BankTransactionRow(transaction: tx)
                    }
                    .disabled(!tx.credit || tx.availableAmount.isZero || !environment.canCreateSettlement)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if canClassify(tx) {
                            Button("Classify") {
                                classifyDraft = ClassifyBankTransactionDraft()
                                classifyTarget = tx
                            }
                            .tint(.orange)
                            .accessibilityLabel(Text("Classify"))
                            .accessibilityHint(Text("Opens classify sheet — removes from unmatched without a settlement."))
                            .accessibilityIdentifier(A11yID.bankClassify)
                        }
                    }
                    .contextMenu {
                        if canClassify(tx) {
                            Button("Classify as duplicate / irrelevant…") {
                                classifyDraft = ClassifyBankTransactionDraft()
                                classifyTarget = tx
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Bank Transactions")
        .ksefDynamicTypeFriendly()
        .overlay {
            if environment.isLoadingBankTransactions, environment.bankTransactions.isEmpty {
                ProgressView("Loading…")
            }
        }
        .refreshable { await environment.refreshBankTransactions() }
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await environment.refreshBankTransactions() }
            }
            .accessibilityLabel(Text("Refresh bank transactions"))
            .accessibilityHint(Text("Reloads bank transactions from the server."))
            .accessibilityIdentifier(A11yID.bankRefresh)
        }
        .task(id: environment.selectedOrganizationID) {
            await environment.refreshBankTransactions()
        }
        .sheet(item: $classifyTarget) { tx in
            ClassifyBankTransactionSheet(transaction: tx, draft: $classifyDraft) { classifyTarget = nil }
        }
    }

    private func canClassify(_ tx: BankTransactionSummary) -> Bool {
        environment.canCreateSettlement
            && tx.availableAmount.decimalValue > 0
            && tx.classification == nil
            && !environment.submittingClassifyBankIDs.contains(tx.id)
    }
}

struct ClassifyBankTransactionSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false
    let transaction: BankTransactionSummary
    @Binding var draft: ClassifyBankTransactionDraft
    var onDismiss: () -> Void
    var body: some View {
        let counterparty = PrivacyMasking.counterparty(
            transaction.counterpartyName ?? String(localized: "Unknown counterparty"),
            enabled: privacyMode
        )
        let amountText = PrivacyMasking.amount(
            transaction.availableAmount.displayText,
            enabled: privacyMode
        )
        NavigationStack {
            Form {
                Section {
                    Text(counterparty)
                    Text(amountText)
                        .font(.body)
                        .ksefMoneyLabel()
                        .privacySensitive()
                } header: { Text("Transaction") }
                Section {
                    Picker("Reason", selection: $draft.reason) {
                        ForEach(ClassifyBankTransactionDraft.Reason.allCases) { reason in
                            Text(classifyReasonTitle(reason)).tag(reason)
                        }
                    }
                    TextField("Note", text: $draft.note, axis: .vertical).lineLimit(2...4)
                } footer: {
                    Text("Removes this payment from the unmatched pool without recording a settlement. Pending suggestions for it are cancelled.").font(.caption2)
                }
            }
            .navigationTitle("Classify")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onDismiss) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Classify") {
                        Task {
                            if await environment.classifyBankTransaction(bankTransaction: transaction, draft: draft) {
                                onDismiss()
                            }
                        }
                    }
                    .disabled(environment.submittingClassifyBankIDs.contains(transaction.id))
                    .accessibilityLabel(
                        Text(
                            environment.submittingClassifyBankIDs.contains(transaction.id)
                                ? "Classifying…"
                                : "Classify"
                        )
                    )
                    .accessibilityHint(Text("Removes this payment from the unmatched pool without recording a settlement."))
                    .accessibilityIdentifier(A11yID.bankClassifySubmit)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 280)
        #endif
    }
}

private func classifyReasonTitle(_ reason: ClassifyBankTransactionDraft.Reason) -> LocalizedStringKey {
    switch reason {
    case .duplicate: "Duplicate"
    case .irrelevant: "Irrelevant"
    case .other: "Other"
    }
}

private struct BankTransactionRow: View {
    let transaction: BankTransactionSummary
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    var body: some View {
        let counterparty = PrivacyMasking.counterparty(
            transaction.counterpartyName ?? String(localized: "Unknown counterparty"),
            enabled: privacyMode
        )
        let amountText = PrivacyMasking.amount(transaction.amount.displayText, enabled: privacyMode)
        let availableText = PrivacyMasking.amount(
            transaction.availableAmount.displayText,
            enabled: privacyMode
        )
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(counterparty)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .privacySensitive()
                Spacer(minLength: 8)
                Text(amountText)
                    .font(.body)
                    .ksefMoneyLabel()
                    .privacySensitive()
            }
            HStack {
                Text(transaction.bookingDate).font(.caption).foregroundStyle(.secondary)
                Text(transaction.credit ? String(localized: "Credit") : String(localized: "Debit"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if let classification = transaction.classification {
                    Text(classification.capitalized).font(.caption2).foregroundStyle(.orange)
                }
                Spacer()
                if transaction.credit {
                    Text("Avail \(availableText)", comment: "Bank list available amount; PL: Dostępne %@")
                        .font(.caption2)
                        .ksefMoneyLabel()
                        .foregroundStyle(.secondary)
                        .privacySensitive()
                }
            }
            if let remittance = transaction.remittance, !remittance.isEmpty {
                Text(PrivacyMasking.remittance(remittance, enabled: privacyMode))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .privacySensitive()
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(counterparty), \(amountText), \(transaction.credit ? String(localized: "Credit") : String(localized: "Debit")), \(transaction.bookingDate)"
        )
    }
}
