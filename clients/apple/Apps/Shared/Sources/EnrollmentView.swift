import SwiftUI
import KSeFAppSupport

/// First-run screen: OIDC when configured, otherwise/also enrollment token.
struct EnrollmentView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var serverURLString = AppEnvironment.defaultServerURLString
    @State private var token = ""
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var lastOIDCConfig: OIDCConfiguration?

    private var oidcConfig: OIDCConfiguration? {
        guard let url = URL(string: serverURLString), url.scheme != nil else { return nil }
        let config = OIDCConfiguration.fromEnvironment(serverBaseURL: url)
        return config.isEnabled ? config : nil
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Server URL", text: $serverURLString)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier(A11yID.enrollServerURL)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
            }
            if let oidcConfig {
                Section {
                    Button {
                        signInOIDC(oidcConfig)
                    } label: {
                        if isBusy {
                            ProgressView()
                                .accessibilityLabel(Text("Signing in"))
                        } else {
                            Text("Sign in with organization IdP")
                        }
                    }
                    .disabled(isBusy)
                    .accessibilityLabel(Text("Sign in with organization IdP"))
                    .accessibilityIdentifier(A11yID.enrollOIDC)

                    if let host = oidcConfig.issuerDisplayHost {
                        LabeledContent("Identity provider", value: host)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier(A11yID.enrollOIDCIssuer)
                    }

                    Text("Opens your organization's sign-in page. No passwords are stored on this device.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Organization sign-in")
                }
            }
            Section("Enrollment token") {
                SecureField("ksefen_…", text: $token)
                    .accessibilityIdentifier(A11yID.enrollToken)
                Text("Bootstrap / development path. Prefer organization IdP when configured.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier(A11yID.enrollOIDCError)
                    if let retryConfig = lastOIDCConfig ?? oidcConfig {
                        Button("Try again") {
                            signInOIDC(retryConfig)
                        }
                        .disabled(isBusy)
                        .accessibilityIdentifier(A11yID.enrollOIDCRetry)
                    }
                }
            }
            Section {
                Button {
                    enroll()
                } label: {
                    if isBusy {
                        ProgressView()
                            .accessibilityLabel(Text("Enrolling"))
                    } else {
                        Text("Enroll")
                    }
                }
                .disabled(isBusy || token.isEmpty)
                .accessibilityLabel(Text("Enroll this device"))
                .accessibilityIdentifier(A11yID.enrollSubmit)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Enroll this device")
        .frame(maxWidth: 480)
    }

    private func enroll() {
        guard let url = URL(string: serverURLString), url.scheme != nil else {
            errorMessage = String(localized: "Enter a valid server URL, e.g. http://127.0.0.1:8080")
            return
        }
        errorMessage = nil
        lastOIDCConfig = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await environment.enroll(token: token, serverURL: url)
            } catch {
                errorMessage = EnrollmentUserMessage.classify(error).localizedString
            }
        }
    }

    private func signInOIDC(_ config: OIDCConfiguration) {
        guard let url = URL(string: serverURLString), url.scheme != nil else {
            errorMessage = String(localized: "Enter a valid server URL, e.g. http://127.0.0.1:8080")
            return
        }
        errorMessage = nil
        lastOIDCConfig = config
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await environment.signInWithOIDC(
                    serverURL: url,
                    configuration: config,
                    presenter: ASWebAuthPresenter()
                )
            } catch {
                errorMessage = OIDCUserMessage.classify(error).localizedString
            }
        }
    }
}
