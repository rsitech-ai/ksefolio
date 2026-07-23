import SwiftUI
import KSeFAppSupport
import KSeFDomain

/// Manual settlement editor (design §§8.6 / 18). Amount is Decimal-only wire text.
struct ManualSettlementEditorView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false

    let invoiceID: InvoiceID
    let currency: CurrencyCode
    let expectedResourceVersion: String
    let openAmount: Money

    @State private var draft = ManualSettlementDraft()
    @State private var confirmPresented = false
    @State private var localError: String?

    private var isSubmitting: Bool {
        environment.submittingManualSettlementInvoiceIDs.contains(invoiceID)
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
                if openAmount.isNegative {
                    Text("Credit note: enter a positive amount up to the open magnitude to settle toward zero.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Settlement") {
                // ponytail: TextField stays unmasked — working amount required to submit; display context above is masked.
                TextField("Amount", text: $draft.amountText)
                    .font(.body.monospacedDigit())
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("manualSettlement.amount")

                Picker("Method", selection: $draft.method) {
                    ForEach(ManualSettlementDraft.Method.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .disabled(isSubmitting)

                TextField("Note", text: $draft.note, axis: .vertical)
                    .lineLimit(2...4)
                    .disabled(isSubmitting)
            }

            if let message = localError ?? environment.manualSettlementErrorMessage {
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
                Button("Record settlement") {
                    localError = nil
                    switch draft.validatedMoney(currency: currency) {
                    case .failure(let error):
                        localError = error.description
                    case .success:
                        confirmPresented = true
                    }
                }
                .disabled(isSubmitting || !environment.canCreateSettlement)
                .accessibilityLabel(Text("Record settlement"))
                .accessibilityHint(Text("Records a settlement on the server. Conflicts require refresh and retry."))
                .accessibilityIdentifier("manualSettlement.confirm")
            } footer: {
                Text(
                    environment.canCreateSettlement
                        ? "Confirmation waits for the server. A 409 conflict means refresh and retry."
                        : "Your role cannot create settlements (settlement.create)."
                )
                .font(.caption2)
            }
        }
        .navigationTitle("Manual settlement")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog(
            "Record this settlement?",
            isPresented: $confirmPresented,
            titleVisibility: .visible
        ) {
            Button("Confirm") {
                Task {
                    let ok = await environment.createManualSettlement(
                        invoiceID: invoiceID,
                        draft: draft,
                        currency: currency,
                        expectedResourceVersion: expectedResourceVersion
                    )
                    if ok { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .success(let money) = draft.validatedMoney(currency: currency) {
                Text(
                    "\(draft.method.label) · \(PrivacyMasking.amount(money.displayText, enabled: privacyMode))"
                )
            }
        }
    }
}
