import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFDomain

/// Aging + cash-flow reports (`GET /v1/reports/aging`, `/v1/reports/cash-flow`).
/// Textual summaries are always present for VoiceOver (design §7 Reports).
struct ReportsView: View {
    @Environment(AppEnvironment.self) private var environment
    @AppStorage(PrivacyModePreference.defaultsKey) private var privacyMode = false
    @State private var aging: AgingReportDTO?
    @State private var cashFlow: CashFlowReportDTO?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var loadState = OrganizationScopedLoadState()

    private var loadID: OrganizationScopedLoadID {
        OrganizationScopedLoadID(
            organizationID: environment.selectedOrganizationID,
            resourceID: "reports"
        )
    }
    private var scopeIsCurrent: Bool { loadState.isActive(loadID) }
    private var visibleAging: AgingReportDTO? { scopeIsCurrent ? aging : nil }
    private var visibleCashFlow: CashFlowReportDTO? { scopeIsCurrent ? cashFlow : nil }
    private var visibleErrorMessage: String? { scopeIsCurrent ? errorMessage : nil }
    private var hasData: Bool { visibleAging != nil || visibleCashFlow != nil }

    var body: some View {
        List {
            if let errorMessage = visibleErrorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            if let aging = visibleAging {
                Section {
                    Text(maskedSummary(aging.accessibilitySummary))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(maskedSummary(aging.accessibilitySummary)))
                        .accessibilityHint(Text("Textual aging totals for VoiceOver; amounts may be masked in privacy mode."))
                        .accessibilityIdentifier(A11yID.reportsSummary)
                } header: {
                    Text("Aging summary", comment: "Reports a11y summary; PL: Podsumowanie wiekowania")
                }

                AgingSideSection(
                    title: String(localized: "Receivables", comment: "Reports section; PL: Należności"),
                    side: aging.receivables,
                    privacyMode: privacyMode
                )
                AgingSideSection(
                    title: String(localized: "Payables", comment: "Reports section; PL: Zobowiązania"),
                    side: aging.payables,
                    privacyMode: privacyMode
                )

                Section {
                    LabeledContent("As of") {
                        Text(aging.asOf)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    LabeledContent("Currency") {
                        Text(aging.currency)
                    }
                } footer: {
                    Text(
                        "Amounts are exact decimal strings from the server. Buckets use due-date age (not_due, 1–30, 31–60, 61–90, over 90)."
                    )
                }
            }

            if let cashFlow = visibleCashFlow {
                Section {
                    Text(maskedSummary(cashFlow.accessibilitySummary))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(maskedSummary(cashFlow.accessibilitySummary)))
                        .accessibilityHint(Text("Textual cash-flow totals for VoiceOver; amounts may be masked in privacy mode."))
                        .accessibilityIdentifier(A11yID.reportsCashFlowSummary)
                } header: {
                    Text("Cash-flow summary", comment: "Reports a11y; PL: Podsumowanie przepływów")
                }

                CashFlowSideSection(
                    title: String(
                        localized: "Upcoming receivables",
                        comment: "Cash-flow section; PL: Nadchodzące należności"
                    ),
                    side: cashFlow.receivables,
                    privacyMode: privacyMode
                )
                CashFlowSideSection(
                    title: String(
                        localized: "Upcoming payables",
                        comment: "Cash-flow section; PL: Nadchodzące zobowiązania"
                    ),
                    side: cashFlow.payables,
                    privacyMode: privacyMode
                )

                Section {
                    LabeledContent("As of") {
                        Text(cashFlow.asOf)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    LabeledContent("Currency") {
                        Text(cashFlow.currency)
                    }
                } footer: {
                    Text(
                        "Upcoming open amounts by due-date window (next 7, 8–14, 15–30, 31–90 days). Overdue and undated excluded."
                    )
                }
            }

            if !isLoading, visibleErrorMessage == nil, !hasData {
                ContentUnavailableView(
                    "No report data",
                    systemImage: "chart.bar",
                    description: Text("Synchronize and refresh to load aging and cash-flow reports.")
                )
            }
        }
        .navigationTitle("Reports")
        .overlay {
            if isLoading && !hasData {
                ProgressView()
            }
        }
        .refreshable { await reload() }
        .task(id: loadID) {
            await reload()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await reload() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .accessibilityLabel(Text("Refresh reports"))
                .accessibilityHint(Text("Reloads aging and cash-flow reports from the server."))
                .accessibilityIdentifier(A11yID.reportsRefresh)
                .disabled(isLoading)
            }
        }
    }

    /// Closed summary when privacy mode hides amounts (design §§9.1, 29.4).
    private func maskedSummary(_ summary: String) -> String {
        privacyMode
            ? String(localized: "Amounts hidden in privacy mode.")
            : summary
    }

    private func reload() async {
        let request = loadState.start(loadID)
        if request.scopeChanged {
            aging = nil
            cashFlow = nil
            errorMessage = nil
        }
        isLoading = true
        defer {
            if loadState.accepts(request) {
                isLoading = false
            }
        }

        async let agingResult = environment.loadAgingReport()
        async let cashFlowResult = environment.loadCashFlowReport()
        let agingLoad = await agingResult
        let cashFlowLoad = await cashFlowResult

        guard loadState.accepts(request) else { return }
        aging = agingLoad.report
        cashFlow = cashFlowLoad.report
        errorMessage = [agingLoad.errorMessage, cashFlowLoad.errorMessage]
            .compactMap { $0 }
            .first
    }
}

private struct AgingSideSection: View {
    let title: String
    let side: AgingSideDTO
    let privacyMode: Bool

    private var totalText: String {
        PrivacyMasking.amount("\(side.total) \(side.currency)", enabled: privacyMode)
    }

    var body: some View {
        Section {
            LabeledContent("Total") {
                Text(totalText)
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
            ForEach(side.buckets) { bucket in
                let amountText = PrivacyMasking.amount(
                    "\(bucket.amount) \(side.currency)",
                    enabled: privacyMode
                )
                LabeledContent(bucket.displayLabel) {
                    Text(amountText)
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
                .accessibilityLabel(
                    Text(
                        String(
                            localized: "\(bucket.displayLabel): \(amountText)"
                        )
                    )
                )
            }
        } header: {
            Text(title)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            Text(
                privacyMode
                    ? String(localized: "\(title). Total \(totalText).")
                    : String(
                        localized: "\(title). Total \(side.total) \(side.currency). \(side.bucketSummary)"
                    )
            )
        )
    }
}

private struct CashFlowSideSection: View {
    let title: String
    let side: CashFlowSideDTO
    let privacyMode: Bool

    private var totalText: String {
        PrivacyMasking.amount("\(side.total) \(side.currency)", enabled: privacyMode)
    }

    var body: some View {
        Section {
            LabeledContent("Total") {
                Text(totalText)
                    .font(.body.monospacedDigit())
                    .privacySensitive()
            }
            ForEach(side.buckets) { bucket in
                let amountText = PrivacyMasking.amount(
                    "\(bucket.amount) \(side.currency)",
                    enabled: privacyMode
                )
                LabeledContent(bucket.displayLabel) {
                    Text(amountText)
                        .font(.body.monospacedDigit())
                        .privacySensitive()
                }
                .accessibilityLabel(
                    Text(
                        String(
                            localized: "\(bucket.displayLabel): \(amountText)"
                        )
                    )
                )
            }
        } header: {
            Text(title)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            Text(
                privacyMode
                    ? String(localized: "\(title). Total \(totalText).")
                    : String(
                        localized: "\(title). Total \(side.total) \(side.currency). \(side.bucketSummary)"
                    )
            )
        )
    }
}
