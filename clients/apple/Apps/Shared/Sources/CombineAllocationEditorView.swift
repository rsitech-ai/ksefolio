import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// macOS-primary many-to-one allocation: multi-select unmatched bank txs → one invoice.
struct CombineAllocationEditorView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    let invoiceID: InvoiceID
    let currency: CurrencyCode
    let expectedResourceVersion: String
    let openAmount: Money

    @State private var draft = CombineAllocationDraft()
    @State private var confirmPresented = false
    @State private var overpaymentConfirmPresented = false
    @State private var pendingExcess: Decimal = 0
    @State private var localError: String?

    private var isSubmitting: Bool {
        environment.submittingCombineAllocationInvoiceIDs.contains(invoiceID)
    }

    private var unmatchedCredits: [BankTransactionSummary] {
        environment.bankTransactions.filter {
            $0.credit
                && !$0.availableAmount.isZero
                && !$0.availableAmount.isNegative
                && $0.availableAmount.currency == currency
        }
    }

    private var selectedTotal: Decimal {
        unmatchedCredits
            .filter { draft.selectedIDs.contains($0.id) }
            .reduce(Decimal.zero) { $0 + $1.availableAmount.decimalValue }
    }

    private var selectedTotalText: String {
        let raw = unmatchedCredits
            .filter { draft.selectedIDs.contains($0.id) }
            .reduce(Money(rawAmount: "0", currency: currency)) { partial, tx in
                partial?.adding(tx.availableAmount)
            }?
            .displayText ?? "—"
        return PrivacyMasking.amount(raw, enabled: privacyMode)
    }

    var body: some View {
        let openText = PrivacyMasking.amount(openAmount.displayText, enabled: privacyMode)
        Form {
            Section("Invoice") {
                LabeledContent("Open balance") {
                    Text(openText)
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
                LabeledContent("Currency", value: currency.rawValue)
            }

            Section("Unmatched bank transactions") {
                if unmatchedCredits.isEmpty {
                    Text(String(localized: "No unmatched credit transactions in \(currency.rawValue)."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(unmatchedCredits) { tx in
                        Toggle(isOn: Binding(
                            get: { draft.selectedIDs.contains(tx.id) },
                            set: { on in
                                if on { draft.selectedIDs.insert(tx.id) }
                                else { draft.selectedIDs.remove(tx.id) }
                            }
                        )) {
                            let counterparty = PrivacyMasking.counterparty(
                                tx.counterpartyName ?? tx.id.rawValue,
                                enabled: privacyMode
                            )
                            let availText = PrivacyMasking.amount(
                                tx.availableAmount.displayText,
                                enabled: privacyMode
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(counterparty)
                                    .lineLimit(1)
                                    .privacySensitive()
                                Text(
                                    String(
                                        localized: "Avail \(availText) · \(tx.bookingDate)",
                                        comment: "Combine editor available amount + booking date; PL: Dostępne %@ · %@"
                                    )
                                )
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .privacySensitive()
                            }
                        }
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("combineAllocation.toggle.\(tx.id.rawValue)")
                    }
                }
                LabeledContent("Selected total") {
                    Text(selectedTotalText)
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
            }

            Section("Note") {
                TextField("Optional note", text: $draft.note, axis: .vertical)
                    .lineLimit(2...4)
                    .disabled(isSubmitting)
            }

            if let message = localError ?? environment.combineAllocationErrorMessage {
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
                Button("Allocate selected") {
                    localError = nil
                    let banks = Dictionary(uniqueKeysWithValues: unmatchedCredits.map { ($0.id, $0) })
                    switch draft.validated(
                        open: openAmount,
                        expectedInvoiceResourceVersion: expectedResourceVersion,
                        banksByID: banks,
                        allowOverpayment: false
                    ) {
                    case .failure(.needsOverpaymentConsent(let excess)):
                        pendingExcess = excess
                        overpaymentConfirmPresented = true
                    case .failure(let error):
                        localError = error.description
                    case .success:
                        confirmPresented = true
                    }
                }
                .disabled(isSubmitting || !environment.canCreateSettlement)
                .accessibilityIdentifier("combineAllocation.confirm")
            } footer: {
                Text(
                    environment.canCreateSettlement
                        ? "Each selected bank transaction is fully consumed. Total may be less than open (partial payment); must not exceed open."
                        : "Your role cannot create settlements (settlement.create)."
                )
                .font(.caption2)
            }
        }
        .navigationTitle("Combine payments")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if environment.bankTransactions.isEmpty {
                await environment.refreshBankTransactions()
            }
        }
        .confirmationDialog(
            "Allocate selected payments?",
            isPresented: $confirmPresented,
            titleVisibility: .visible
        ) {
            Button("Confirm") {
                Task {
                    let ok = await environment.createCombineAllocation(
                        invoiceID: invoiceID,
                        openAmount: openAmount,
                        expectedResourceVersion: expectedResourceVersion,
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
                    localized: "\(draft.selectedIDs.count) transactions · selected \(selectedTotalText) \(currency.rawValue)"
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
                    let ok = await environment.createCombineAllocation(
                        invoiceID: invoiceID,
                        openAmount: openAmount,
                        expectedResourceVersion: expectedResourceVersion,
                        draft: draft,
                        allowOverpayment: true
                    )
                    if ok { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let excessText = PrivacyMasking.amount(
                String(describing: pendingExcess),
                enabled: privacyMode
            )
            Text(
                String(
                    localized: "Selected total exceeds open by \(excessText) \(currency.rawValue). Invoice will be marked overpaid."
                )
            )
        }
    }
}
