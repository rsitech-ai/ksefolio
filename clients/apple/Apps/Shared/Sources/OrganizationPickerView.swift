import SwiftUI
import KSeFAPI
import KSeFAppSupport
import KSeFDomain

/// Organization switcher: name + NIP, persists preference, re-scopes sync.
struct OrganizationPickerView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        List {
            if environment.organizations.isEmpty {
                ContentUnavailableView(
                    "No organizations",
                    systemImage: "building.2",
                    description: Text("Synchronize to load memberships.")
                )
            } else {
                Section {
                    ForEach(environment.organizations, id: \.id) { organization in
                        Button {
                            Task {
                                await environment.selectOrganization(
                                    OrganizationID(rawValue: organization.id)
                                )
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(organization.name)
                                    if let nip = organization.nip, !nip.isEmpty {
                                        Text(String(localized: "NIP \(nip)"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if environment.selectedOrganizationID?.rawValue == organization.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .accessibilityLabel(environment.organizationDisplayName(organization))
                    }
                } footer: {
                    Text(
                        "Switching organization clears on-screen lists and resumes that organization’s own change-feed cursor."
                    )
                }
            }
        }
        .navigationTitle("Organizations")
    }
}
