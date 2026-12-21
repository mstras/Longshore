import SwiftUI

struct AddServerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// Pass an existing server to edit; nil to create a new one.
    var editing: Server?

    @State private var name = ""
    @State private var urlString = "https://"
    @State private var authMethod: AuthMethod = .apiToken
    @State private var username = ""
    @State private var secret = ""
    @State private var environmentID = ""
    @State private var allowInsecureTLS = false
    @State private var pinnedCertificatePEM = ""

    @State private var isTesting = false
    @State private var testResult: TestResult?

    enum TestResult: Equatable {
        case success(String)
        case failure(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Name  e.g. homeserv", text: $name)
                    TextField("URL  (https://host:3000)", text: $urlString)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                Section {
                    Picker("Method", selection: $authMethod) {
                        ForEach(AuthMethod.allCases) { Text($0.label).tag($0) }
                    }
                    if authMethod == .credentials {
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $secret)
                    } else {
                        SecureField("API Token (dh_...)", text: $secret)
                            .font(.subheadline.monospaced())
                            .textInputAutocapitalization(.never)
                    }
                } header: {
                    Text("Authentication")
                } footer: {
                    Text("Credentials are stored exclusively in the iOS Keychain on this device.")
                }

                Section {
                    TextField("Initial Environment ID (optional)", text: $environmentID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pinned certificate (PEM, optional)")
                            .font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $pinnedCertificatePEM)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 80)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Toggle("Allow any certificate (insecure)", isOn: $allowInsecureTLS)
                        .disabled(!pinnedCertificatePEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Advanced & TLS")
                } footer: {
                    Text("For self-signed servers, paste the server's certificate (PEM) to pin it — this validates TLS securely. The blanket toggle disables TLS verification entirely and is ignored when a pinned certificate is set.")
                }

                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            if isTesting {
                                ProgressView()
                            } else if case .success = testResult {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.Color.running)
                            }
                        }
                    }
                    .disabled(!canSave || isTesting)

                    if case .success(let summary) = testResult {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(Theme.Color.running)
                    } else if case .failure(let message) = testResult {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(Theme.Color.error)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle(editing == nil ? "Add Server" : "Edit Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .onAppear(perform: loadForEditing)
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty &&
        Server(name: name, urlString: urlString).baseURL != nil
    }

    private func loadForEditing() {
        guard let editing else { return }
        name = editing.name
        urlString = editing.urlString
        authMethod = editing.authMethod
        username = editing.username
        environmentID = editing.selectedEnvironmentID
        allowInsecureTLS = editing.allowInsecureTLS
        pinnedCertificatePEM = editing.pinnedCertificatePEM
        secret = KeychainStore.secret(for: editing.id) ?? ""
    }

    private func buildServer() -> Server {
        var server = editing ?? Server(name: name, urlString: urlString)
        server.name = name.trimmingCharacters(in: .whitespaces)
        server.urlString = Server.normalizedURLString(urlString)
        server.authMethod = authMethod
        server.username = username.trimmingCharacters(in: .whitespaces)
        server.selectedEnvironmentID = environmentID.trimmingCharacters(in: .whitespaces)
        server.allowInsecureTLS = allowInsecureTLS
        server.pinnedCertificatePEM = pinnedCertificatePEM.trimmingCharacters(in: .whitespacesAndNewlines)
        return server
    }

    private func testConnection() async {
        isTesting = true
        testResult = nil
        defer { isTesting = false }

        // Pass `secretOverride` directly so testing never leaks orphaned entries
        // into Keychain or overwrites an existing server's stored credential.
        let server = buildServer()
        let client = APIClient(server: server, secretOverride: secret)
        do {
            try await client.authenticate()
            let envs = try? await client.environments()
            let count = envs?.count ?? 0
            Haptics.notify(.success)
            testResult = .success(
                count > 0
                    ? "Connected — found \(count) Docker environment\(count == 1 ? "" : "s")."
                    : "Connected and authenticated."
            )
        } catch {
            Haptics.notify(.error)
            testResult = .failure(error.localizedDescription)
        }
    }

    private func save() {
        Haptics.notify(.success)
        let server = buildServer()
        if editing == nil {
            appState.addServer(server, secret: secret)
        } else {
            appState.updateServer(server, secret: secret)
        }
        dismiss()
    }
}

#Preview {
    AddServerView().environment(AppState())
}
