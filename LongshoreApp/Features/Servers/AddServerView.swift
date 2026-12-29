import SwiftUI
import UniformTypeIdentifiers

struct AddServerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// Pass an existing server to edit; nil to create a new one.
    var editing: Server?

    @State private var name = ""
    @State private var urlString = "https://"
    @State private var backendKind: BackendKind = .dockhand
    @State private var authMethod: AuthMethod = .apiToken
    @State private var username = ""
    @State private var secret = ""
    @State private var environmentID = ""
    @State private var allowInsecureTLS = false
    @State private var pinnedCertificatePEM = ""
    @State private var clientIdentityData: Data?
    @State private var clientIdentityFilename: String?
    @State private var showingCertImporter = false
    @State private var certImportError: String?

    @State private var isTesting = false
    @State private var testResult: TestResult?

    enum TestResult: Equatable {
        case success(String)
        case failure(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Backend", selection: $backendKind) {
                        ForEach(BackendKind.allCases) { kind in
                            Text(kind.shortLabel).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: backendKind) { _, newKind in
                        if !newKind.supportedAuthMethods.contains(authMethod) {
                            authMethod = newKind.defaultAuthMethod
                        }
                        if newKind == .dockerEngine && editing == nil && urlString == "https://" {
                            urlString = "http://"
                        } else if newKind != .dockerEngine && editing == nil && urlString == "http://" {
                            urlString = "https://"
                        }
                        testResult = nil
                    }
                } header: {
                    HStack(spacing: 6) {
                        Image(systemName: backendKind.symbol)
                            .foregroundStyle(backendKind.tint)
                        Text("Server Type")
                    }
                } footer: {
                    Text(backendHelp)
                }

                Section("Server") {
                    TextField("Name  e.g. homeserv", text: $name)
                    TextField("URL  (\(backendKind.defaultURLPlaceholder))", text: $urlString)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                authSection

                Section {
                    if backendKind != .dockerEngine {
                        TextField(
                            backendKind == .portainer
                                ? "Initial Endpoint ID (optional)"
                                : "Initial Environment ID (optional)",
                            text: $environmentID
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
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
            .fileImporter(
                isPresented: $showingCertImporter,
                allowedContentTypes: [.pkcs12]
            ) { result in
                handleCertImport(result)
            }
            .onAppear(perform: loadForEditing)
        }
    }

    private var backendHelp: String {
        switch backendKind {
        case .dockhand:
            return "Connects to your self-hosted Dockhand instance over its REST/WebSocket API (default port 3000). Use an API token (Profile → API tokens) or your username and password."
        case .portainer:
            return "Connects to Portainer CE/BE (default HTTPS port 9443). Generate an API access token under My account → Access tokens and paste it above. Longshore proxies Docker calls through the selected endpoint."
        case .dockerEngine:
            return "Connects straight to a Docker Engine API socket. Exposing it over plain TCP (:2375) is unauthenticated — only do this on a trusted LAN. For anything reachable, enable TLS (:2376) and import a client certificate: convert your client cert + key to a .p12 bundle (openssl pkcs12 -export -inkey key.pem -in cert.pem -out client.p12) and select Client TLS Cert below."
        }
    }

    private var authSection: some View {
        Section {
            Picker("Method", selection: $authMethod) {
                ForEach(backendKind.supportedAuthMethods) { Text($0.label).tag($0) }
            }

            switch authMethod {
            case .credentials:
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $secret)

            case .apiToken:
                SecureField(
                    backendKind == .portainer ? "API Token (ptr_...)" : "API Token (dh_...)",
                    text: $secret
                )
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)

            case .none:
                Text("No authentication headers will be sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .clientCertificate:
                HStack {
                    Button {
                        showingCertImporter = true
                    } label: {
                        Label(
                            clientIdentityData == nil ? "Import Client Certificate (.p12)" : "Replace Certificate (.p12)",
                            systemImage: "key.fill"
                        )
                    }
                    Spacer()
                    if clientIdentityData != nil {
                        Button("Clear", role: .destructive) {
                            clientIdentityData = nil
                            clientIdentityFilename = nil
                        }
                        .font(.caption)
                    }
                }
                if let data = clientIdentityData, !data.isEmpty {
                    Label(
                        clientIdentityFilename ?? "Client certificate loaded (\(Format.bytes(Double(data.count))))",
                        systemImage: "checkmark.seal.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(Theme.Color.running)
                }
                if let certImportError {
                    Text(certImportError)
                        .font(.caption)
                        .foregroundStyle(Theme.Color.error)
                }
                SecureField("Certificate Passphrase (optional)", text: $secret)
            }
        } header: {
            Text("Authentication")
        } footer: {
            Text(authFooterText)
        }
    }

    private var authFooterText: String {
        if backendKind == .dockerEngine && authMethod == .none {
            return "Exposing the Docker socket without TLS is risky. Prefer a restricted socket proxy (such as tecnativa/docker-socket-proxy) on a trusted LAN, or enable mTLS on port 2376."
        }
        if backendKind == .dockerEngine && authMethod == .clientCertificate {
            return "Import a PKCS#12 (.p12/.pfx) bundle containing your client certificate and private key. Stored exclusively in the iOS Keychain on this device."
        }
        return "Credentials are stored exclusively in the iOS Keychain on this device."
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty &&
        Server(name: name, urlString: urlString, backendKind: backendKind).baseURL != nil
    }

    private func loadForEditing() {
        guard let editing else { return }
        name = editing.name
        urlString = editing.urlString
        backendKind = editing.backendKind
        authMethod = editing.authMethod
        username = editing.username
        environmentID = editing.selectedEnvironmentID
        allowInsecureTLS = editing.allowInsecureTLS
        pinnedCertificatePEM = editing.pinnedCertificatePEM
        secret = KeychainStore.secret(for: editing.id) ?? ""
        if editing.authMethod == .clientCertificate {
            clientIdentityData = KeychainStore.clientIdentityData(for: editing.id)
            if clientIdentityData != nil {
                clientIdentityFilename = "Saved client certificate"
            }
        }
    }

    private func handleCertImport(_ result: Result<URL, Error>) {
        certImportError = nil
        switch result {
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard !data.isEmpty else {
                    certImportError = "The selected certificate file is empty."
                    return
                }
                clientIdentityData = data
                clientIdentityFilename = url.lastPathComponent
            } catch {
                certImportError = error.localizedDescription
            }
        case .failure(let error):
            certImportError = error.localizedDescription
        }
    }

    private func buildServer() -> Server {
        var server = editing ?? Server(name: name, urlString: urlString, backendKind: backendKind)
        server.name = name.trimmingCharacters(in: .whitespaces)
        server.urlString = Server.normalizedURLString(urlString)
        server.backendKind = backendKind
        server.authMethod = authMethod
        server.username = username.trimmingCharacters(in: .whitespaces)
        server.selectedEnvironmentID = backendKind == .dockerEngine
            ? ""
            : environmentID.trimmingCharacters(in: .whitespaces)
        server.allowInsecureTLS = allowInsecureTLS
        server.pinnedCertificatePEM = pinnedCertificatePEM.trimmingCharacters(in: .whitespacesAndNewlines)
        return server
    }

    private func testConnection() async {
        isTesting = true
        testResult = nil
        defer { isTesting = false }

        // Pass overrides directly so testing never leaks orphaned entries
        // into Keychain or overwrites an existing server's stored credential.
        let server = buildServer()
        let client = AppState.makeBackend(
            for: server,
            secretOverride: secret,
            clientIdentityDataOverride: clientIdentityData
        )
        do {
            try await client.authenticate()
            let envs = try? await client.environments()
            let count = envs?.count ?? 0
            Haptics.notify(.success)
            switch backendKind {
            case .dockerEngine:
                testResult = .success("Connected to Docker Engine daemon.")
            case .portainer:
                testResult = .success(
                    count > 0
                        ? "Connected — found \(count) Portainer endpoint\(count == 1 ? "" : "s")."
                        : "Connected and authenticated."
                )
            case .dockhand:
                testResult = .success(
                    count > 0
                        ? "Connected — found \(count) Docker environment\(count == 1 ? "" : "s")."
                        : "Connected and authenticated."
                )
            }
        } catch {
            Haptics.notify(.error)
            testResult = .failure(error.localizedDescription)
        }
    }

    private func save() {
        Haptics.notify(.success)
        let server = buildServer()
        let identityToSave: Data? = authMethod == .clientCertificate ? (clientIdentityData ?? Data()) : nil
        if editing == nil {
            appState.addServer(server, secret: secret, clientIdentityData: identityToSave)
        } else {
            appState.updateServer(server, secret: secret, clientIdentityData: identityToSave)
        }
        dismiss()
    }
}

#Preview {
    AddServerView().environment(AppState())
}
