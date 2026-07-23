import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Focused one-to-many allocation editor (design §8.6). macOS-primary; Decimal-only.
struct SplitAllocationEditorView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    let transaction: BankTransactionSummary

    @State private var draft = SplitAllocationDraft()
    @State private var confirmPresented = false
    @State private var overpaymentConfirmPresented = false
    @State private var localError: String?

    private var available: Money { transaction.availableAmount }
    private var isSubmitting: Bool {
        environment.submittingSplitAllocationBankIDs.contains(transaction.id)
    }

    private var openInvoices: [InvoiceSummary] {
        environment.invoices.filter {
            !$0.openAmount.isZero
                && $0.openAmount.currency == available.currency
                && !$0.openAmount.isNegative
        }
    }

    var body: some View {
        let availableText = PrivacyMasking.amount(available.displayText, enabled: privacyMode)
        let counterparty = PrivacyMasking.counterparty(
            transaction.counterpartyName ?? "—",
            enabled: privacyMode
        )
        Form {
            Section("Bank transaction") {
                LabeledContent("Counterparty") {
                    Text(counterparty)
                        .privacySensitive()
                }
                LabeledContent("Available") {
                    Text(availableText)
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
                LabeledContent("Currency", value: available.currency.rawValue)
            }

            Section("Allocation lines") {
                ForEach($draft.lines) { $line in
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Invoice", selection: $line.invoiceID) {
                            Text("Select…").tag(Optional<InvoiceID>.none)
                            ForEach(openInvoices) { inv in
                                // Format key `%@ · open %@` — avoid verbatim concatenation.
                                let openText = PrivacyMasking.amount(
                                    inv.openAmount.displayText,
                                    enabled: privacyMode
                                )
                                Text(String(localized: "\(inv.invoiceNumber) · open \(openText)"))
                                    .tag(Optional(inv.id))
                            }
                        }
                        .disabled(isSubmitting)

                        // ponytail: TextField stays unmasked — working amount required to submit.
                        TextField("Amount", text: $line.amountText)
                            .font(.body.monospacedDigit())
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .disabled(isSubmitting)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { draft.lines.remove(atOffsets: $0) }

                Button("Add line") {
                    draft.lines.append(SplitAllocationDraft.Line())
                }
                .disabled(isSubmitting)
            }

            Section("Note") {
                TextField("Optional note", text: $draft.note, axis: .vertical)
                    .lineLimit(2...4)
                    .disabled(isSubmitting)
            }

            if let message = localError ?? environment.splitAllocationErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            if isSubmitting {
                Section {
                    Label("Pending server confirmation…", systemImage: "clock")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Record allocation") {
                    localError = nil
                    switch validatedLines(allowOverpayment: false) {
                    case .failure(.needsOverpaymentConsent):
                        overpaymentConfirmPresented = true
                    case .failure(let error):
                        localError = error.description
                    case .success:
                        confirmPresented = true
                    }
                }
                .disabled(isSubmitting || !environment.canCreateSettlement)
                .accessibilityIdentifier("splitAllocation.confirm")
            } footer: {
                Text(
                    environment.canCreateSettlement
                        ? "Line amounts must sum exactly to bank available. A line may be less than an invoice open balance (partial payment). Server enforces conservation."
                        : "Your role cannot create settlements (settlement.create)."
                )
                .font(.caption2)
            }
        }
        .navigationTitle("Split allocation")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog(
            "Allocate this payment across invoices?",
            isPresented: $confirmPresented,
            titleVisibility: .visible
        ) {
            Button("Confirm") {
                Task {
                    let ok = await environment.createSplitAllocation(
                        bankTransaction: transaction,
                        draft: draft,
                        allowOverpayment: false
                    )
                    if ok { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                String(
                    localized: "Available \(availableText) across \(draft.lines.count) lines."
                )
            )
        }
        .confirmationDialog(
            "Confirm overpayment?",
            isPresented: $overpaymentConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Confirm overpayment", role: .destructive) {
                Task {
                    let ok = await environment.createSplitAllocation(
                        bankTransaction: transaction,
                        draft: draft,
                        allowOverpayment: true
                    )
                    if ok { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One or more lines exceed open balance. Invoice will be marked overpaid.")
        }
    }

    private func validatedLines(allowOverpayment: Bool) -> Result<[SplitAllocationDraft.ValidatedLine], SplitAllocationDraft.ValidationError> {
        var openByInvoice: [InvoiceID: (open: Money, version: String)] = [:]
        for inv in openInvoices {
            openByInvoice[inv.id] = (inv.openAmount, inv.resourceVersion)
        }
        return draft.validated(available: available, openByInvoice: openByInvoice, allowOverpayment: allowOverpayment)
    }
}
