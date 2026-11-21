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
        case success
        case failure(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Name", text: $name)
                    TextField("URL (https://host:port)", text: $urlString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                Section("Authentication") {
                    Picker("Method", selection: $authMethod) {
                        ForEach(AuthMethod.allCases) { Text($0.label).tag($0) }
                    }
                    if authMethod == .credentials {
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $secret)
                    } else {
                        SecureField("API Token", text: $secret)
                            .textInputAutocapitalization(.never)
                    }
                }

                Section {
                    TextField("Environment ID (optional)", text: $environmentID)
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
                    Text("Advanced")
                } footer: {
                    Text("For self-signed servers, paste the server's certificate (PEM) to pin it — this validates TLS securely. The blanket \"allow any certificate\" toggle disables validation entirely and should only be used on trusted internal networks; it's ignored when a pinned certificate is set.")
                }

                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            if isTesting { ProgressView() }
                            else if testResult == .success {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Color.running)
                            }
                        }
                    }
                    .disabled(!canSave || isTesting)

                    if case .failure(let message) = testResult {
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
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
            .onAppear(perform: loadForEditing)
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty &&
        URL(string: urlString)?.host != nil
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
        server.name = name
        server.urlString = urlString
        server.authMethod = authMethod
        server.username = username
        server.selectedEnvironmentID = environmentID
        server.allowInsecureTLS = allowInsecureTLS
        server.pinnedCertificatePEM = pinnedCertificatePEM.trimmingCharacters(in: .whitespacesAndNewlines)
        return server
    }

    private func testConnection() async {
        isTesting = true
        defer { isTesting = false }
        let server = buildServer()
        KeychainStore.setSecret(secret, for: server.id)
        let client = APIClient(server: server)
        do {
            try await client.authenticate()
            _ = try await client.systemInfo()
            testResult = .success
        } catch {
            testResult = .failure(error.localizedDescription)
        }
    }

    private func save() {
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
