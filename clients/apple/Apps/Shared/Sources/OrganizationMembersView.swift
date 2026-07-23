import SwiftUI
import KSeFAPI
import KSeFAppSupport

/// Minimal organization member list with role change for `organization.manage`.
struct OrganizationMembersView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var members: [OrganizationMemberDTO] = []
    @State private var errorMessage: String?
    @State private var actionError: String?
    @State private var isLoading = false
    @State private var loadState = OrganizationScopedLoadState()

    /// API wire role enums — never localize these values; UI display uses `displayLabel(for:)`.
    private static let roleOptions = [
        "owner", "administrator", "accountant", "reviewer", "viewer",
    ]

    private var loadID: OrganizationScopedLoadID {
        OrganizationScopedLoadID(
            organizationID: environment.selectedOrganizationID,
            resourceID: "members"
        )
    }
    private var scopeIsCurrent: Bool { loadState.isActive(loadID) }
    private var visibleMembers: [OrganizationMemberDTO] { scopeIsCurrent ? members : [] }
    private var visibleErrorMessage: String? { scopeIsCurrent ? errorMessage : nil }
    private var visibleActionError: String? { scopeIsCurrent ? actionError : nil }

    /// Localized UI label for a wire role. Unknown roles fall back to the wire string.
    static func displayLabel(for role: String) -> String {
        switch role {
        case "owner": String(localized: "Owner")
        case "administrator": String(localized: "Administrator")
        case "accountant": String(localized: "Accountant")
        case "reviewer": String(localized: "Reviewer")
        case "viewer": String(localized: "Viewer")
        default: role
        }
    }

    var body: some View {
        List {
            if let errorMessage = visibleErrorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            if let actionError = visibleActionError {
                Section {
                    Label(actionError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }

            Section {
                if visibleMembers.isEmpty, visibleErrorMessage == nil, !isLoading {
                    Text("No members loaded.")
                        .foregroundStyle(.secondary)
                }
                ForEach(visibleMembers) { member in
                    MemberRow(
                        member: member,
                        canManage: environment.canManageOrganization,
                        roles: Self.roleOptions
                    ) { newRole in
                        Task { await changeRole(member: member, role: newRole) }
                    }
                }
            } header: {
                Text("Members", comment: "Org members section; PL: Członkowie")
            } footer: {
                if environment.canManageOrganization {
                    Text("Role changes are audited. The organization always keeps at least one owner.")
                } else {
                    Text("Read-only — requires organization.manage to change roles.")
                }
            }
        }
        .navigationTitle("Members")
        .overlay {
            if isLoading && visibleMembers.isEmpty {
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
                .accessibilityLabel(Text("Refresh members"))
                .accessibilityHint(Text("Reloads organization members from the server."))
                .accessibilityIdentifier(A11yID.membersRefresh)
                .disabled(isLoading)
            }
        }
    }

    private func reload() async {
        let request = loadState.start(loadID)
        if request.scopeChanged {
            members = []
            errorMessage = nil
            actionError = nil
        }
        isLoading = true
        defer {
            if loadState.accepts(request) {
                isLoading = false
            }
        }
        let result = await environment.loadOrganizationMembers()
        guard loadState.accepts(request) else { return }
        members = result.members
        errorMessage = result.errorMessage
    }

    private func changeRole(member: OrganizationMemberDTO, role: String) async {
        guard role != member.role else { return }
        actionError = nil
        let result = await environment.updateOrganizationMemberRole(
            userID: member.userID,
            role: role
        )
        if let error = result.errorMessage {
            actionError = error
            return
        }
        if let updated = result.member {
            if let index = members.firstIndex(where: { $0.userID == updated.userID }) {
                members[index] = updated
            }
        }
    }
}

private struct MemberRow: View {
    let member: OrganizationMemberDTO
    let canManage: Bool
    let roles: [String]
    let onRoleChange: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(member.displayName)
                .font(.body)
            if let email = member.email, !email.isEmpty {
                Text(email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No email on file")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if canManage {
                Picker("Role", selection: roleBinding) {
                    ForEach(roles, id: \.self) { role in
                        Text(OrganizationMembersView.displayLabel(for: role)).tag(role)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(
                    Text("Role for \(member.displayName)")
                )
                .accessibilityHint(Text("Changes the member's organization role. Role changes are audited."))
                .accessibilityIdentifier(A11yID.membersRolePicker)
            } else {
                Text(OrganizationMembersView.displayLabel(for: member.role))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowAccessibilityLabel)
        .accessibilityIdentifier(A11yID.membersRow)
    }

    private var rowAccessibilityLabel: String {
        let email: String = {
            if let email = member.email, !email.isEmpty {
                return email
            }
            return String(localized: "no email")
        }()
        let role = OrganizationMembersView.displayLabel(for: member.role)
        return String(localized: "\(member.displayName), \(email), role \(role)")
    }

    private var roleBinding: Binding<String> {
        Binding(
            get: { member.role },
            set: { onRoleChange($0) }
        )
    }
}
