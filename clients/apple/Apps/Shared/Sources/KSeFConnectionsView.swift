import SwiftUI
import KSeFAPI
import KSeFAppSupport

struct KSeFConnectionsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var connections: [KsefConnectionDTO] = []
    @State private var errorMessage: String?

    private var canRead: Bool {
        environment.hasCapability(KsefConnectionCapability.read)
    }

    var body: some View {
        List {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            Section {
                if !canRead {
                    ContentUnavailableView(
                        "KSeF connections unavailable",
                        systemImage: "cable.connector",
                        description: Text("Read-only list requires ksef_connection.read.")
                    )
                } else if connections.isEmpty, errorMessage == nil {
                    ContentUnavailableView(
                        "No KSeF connections",
                        systemImage: "cable.connector",
                        description: Text(
                            "No KSeF Authentication certificate is provisioned. Add it on the server; this app never imports private keys."
                        )
                    )
                } else {
                    ForEach(connections) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.subject)
                            Text(
                                String(
                                    localized: "\(ConnectionStatusLabel.display(c.status)) · until \(c.validUntil)"
                                )
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Connections")
            } footer: {
                // Single LocalizedStringKey — concatenation would force verbatim Text(String).
                Text(
                    "Certificate subject, status, and validity are shown for connections the organization can read. Private keys never leave the signing provider."
                )
            }
        }
        .navigationTitle("KSeF Connections")
        .task { await reload() }
    }

    private func reload() async {
        guard canRead else { return }
        do {
            connections = try await environment.listKsefConnections()
            errorMessage = nil
        } catch where SettingsUserMessage.isCancellation(error) {
            return
        } catch {
            errorMessage = SettingsUserMessage.classify(error).localizedString
        }
    }
}
