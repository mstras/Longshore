import Foundation
import Network
import Observation
import Security

/// A line of terminal output, tagged by origin so the UI can style input echoes
/// differently from server output.
struct TerminalLine: Identifiable, Hashable {
    enum Kind { case output, input, system }
    let id = UUID()
    let text: String
    let kind: Kind
}

/// Drives an interactive exec ("terminal") session across all three backends:
/// - Dockhand WebSocket JSON framing (`/api/containers/{id}/terminal`)
/// - Portainer exec create + raw WebSocket (`/api/websocket/exec`)
/// - Docker Engine exec create + HTTP/1.1 connection hijack via `Network.framework`
@Observable
final class ExecStream: @unchecked Sendable {
    enum Transport: Sendable {
        case dockhandWS(path: String, env: String, token: String?)
        case portainerWS(
            execCreateURL: URL,
            wsBaseURL: URL,
            endpointID: String,
            headersProvider: @Sendable () async throws -> [String: String],
            wsTokenProvider: @Sendable () async throws -> String?
        )
        case dockerHijack(
            execCreateURL: URL,
            execStartPathPrefix: String,
            clientIdentityData: Data?,
            clientIdentityPassphrase: String?
        )
    }

    private let server: Server
    private let transport: Transport
    private let isDemo: Bool

    private var session: URLSession?
    private var wsTask: URLSessionWebSocketTask?
    private var hijackConnection: NWConnection?
    private var setupTask: Task<Void, Never>?
    private let hijackQueue = DispatchQueue(label: "pro.longshore.exec.hijack")

    var lines: [TerminalLine] = []
    var commandHistory: [String] = []
    var isConnected = false
    var errorMessage: String?

    init(server: Server, path: String, env: String, token: String?, demo: Bool) {
        self.server = server
        self.transport = .dockhandWS(path: path, env: env, token: token)
        self.isDemo = demo
    }

    init(
        server: Server,
        execCreateURL: URL,
        wsBaseURL: URL,
        endpointID: String,
        headersProvider: @escaping @Sendable () async throws -> [String: String],
        wsTokenProvider: @escaping @Sendable () async throws -> String?,
        demo: Bool = false
    ) {
        self.server = server
        self.transport = .portainerWS(
            execCreateURL: execCreateURL,
            wsBaseURL: wsBaseURL,
            endpointID: endpointID,
            headersProvider: headersProvider,
            wsTokenProvider: wsTokenProvider
        )
        self.isDemo = demo
    }

    init(
        server: Server,
        execCreateURL: URL,
        execStartPathPrefix: String = "",
        clientIdentityData: Data? = nil,
        clientIdentityPassphrase: String? = nil,
        demo: Bool = false
    ) {
        self.server = server
        self.transport = .dockerHijack(
            execCreateURL: execCreateURL,
            execStartPathPrefix: execStartPathPrefix,
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase
        )
        self.isDemo = demo
    }

    deinit {
        setupTask?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
        hijackConnection?.cancel()
        session?.invalidateAndCancel()
    }

    private func makeSession(clientIdentityData: Data? = nil, clientIdentityPassphrase: String? = nil) -> URLSession {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        return NetworkSession.make(
            config,
            server: server,
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase
        )
    }

    private func dockhandWebSocketURL(path: String, env: String) -> URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = (comps.scheme?.lowercased() == "https") ? "wss" : "ws"
        let basePath = comps.percentEncodedPath
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        comps.percentEncodedPath = trimmed + path
        comps.queryItems = [URLQueryItem(name: "env", value: env)]
        return comps.url
    }

    // MARK: Lifecycle

    func start(shell: String = "/bin/sh") {
        stop()
        errorMessage = nil
        guard !isDemo else { startDemo(shell: shell); return }

        switch transport {
        case .dockhandWS(let path, let env, let token):
            startDockhandWS(path: path, env: env, token: token, shell: shell)

        case .portainerWS(let execCreateURL, let wsBaseURL, let endpointID, let headersProvider, let wsTokenProvider):
            setupTask = Task { [weak self] in
                await self?.startPortainerWS(
                    execCreateURL: execCreateURL,
                    wsBaseURL: wsBaseURL,
                    endpointID: endpointID,
                    headersProvider: headersProvider,
                    wsTokenProvider: wsTokenProvider,
                    shell: shell
                )
            }

        case .dockerHijack(let execCreateURL, let prefix, let identityData, let passphrase):
            setupTask = Task { [weak self] in
                await self?.startDockerHijack(
                    execCreateURL: execCreateURL,
                    execStartPathPrefix: prefix,
                    clientIdentityData: identityData,
                    clientIdentityPassphrase: passphrase,
                    shell: shell
                )
            }
        }
    }

    func send(command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if commandHistory.last != trimmed {
            commandHistory.append(trimmed)
            if commandHistory.count > 50 { commandHistory.removeFirst() }
        }
        if trimmed == "clear" {
            lines.removeAll()
            if !isDemo { writeStdin("clear\n") }
            return
        }
        append("$ \(trimmed)", kind: .input)
        guard !isDemo else { demoRespond(to: trimmed); return }
        writeStdin(trimmed + "\n")
    }

    /// Sends a raw control sequence (e.g. Ctrl+C `\u{03}`, Tab `\t`).
    func sendControl(_ sequence: String, echo: String? = nil) {
        if let echo { append(echo, kind: .system) }
        guard !isDemo else { return }
        writeStdin(sequence)
    }

    func stop() {
        setupTask?.cancel()
        setupTask = nil

        if case .dockhandWS = transport, wsTask != nil {
            sendDockhandJSON(payload: ["type": "close"])
        }
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil

        hijackConnection?.cancel()
        hijackConnection = nil

        session?.invalidateAndCancel()
        session = nil
        isConnected = false
    }

    // MARK: Stdin routing

    private func writeStdin(_ text: String) {
        switch transport {
        case .dockhandWS:
            sendDockhandJSON(payload: ["type": "stdin", "data": text])

        case .portainerWS:
            wsTask?.send(.string(text)) { [weak self] error in
                if let error {
                    Task { @MainActor in self?.errorMessage = error.localizedDescription }
                }
            }

        case .dockerHijack:
            guard let connection = hijackConnection, let data = text.data(using: .utf8) else { return }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if let error {
                    Task { @MainActor in self?.errorMessage = error.localizedDescription }
                }
            })
        }
    }

    // MARK: Dockhand WebSocket

    private func startDockhandWS(path: String, env: String, token: String?, shell: String) {
        guard let url = dockhandWebSocketURL(path: path, env: env) else {
            errorMessage = "Invalid terminal URL."
            return
        }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let s = makeSession()
        self.session = s
        let ws = s.webSocketTask(with: request)
        self.wsTask = ws
        ws.resume()
        isConnected = true
        append("Connected — \(shell)", kind: .system)
        sendDockhandJSON(payload: ["type": "start", "cmd": shell, "tty": true])
        receiveWebSocket(parseDockhandJSON: true)
    }

    private func sendDockhandJSON(payload: [String: Any]) {
        guard let wsTask,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        wsTask.send(.string(text)) { [weak self] error in
            if let error {
                Task { @MainActor in self?.errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: Portainer Exec WebSocket

    private func startPortainerWS(
        execCreateURL: URL,
        wsBaseURL: URL,
        endpointID: String,
        headersProvider: @Sendable () async throws -> [String: String],
        wsTokenProvider: @Sendable () async throws -> String?,
        shell: String
    ) async {
        do {
            let s = makeSession()
            await MainActor.run { self.session = s }

            let headers = try await headersProvider()
            let execID = try await createExecInstance(
                at: execCreateURL,
                shell: shell,
                headers: headers,
                using: s
            )
            if Task.isCancelled { return }

            guard var comps = URLComponents(url: wsBaseURL, resolvingAgainstBaseURL: false) else {
                throw APIError.invalidURL
            }
            comps.scheme = (comps.scheme?.lowercased() == "https" || comps.scheme?.lowercased() == "wss") ? "wss" : "ws"
            var queryItems = [
                URLQueryItem(name: "endpointId", value: endpointID),
                URLQueryItem(name: "id", value: execID)
            ]
            if let jwt = try await wsTokenProvider(), !jwt.isEmpty {
                queryItems.append(URLQueryItem(name: "token", value: jwt))
            }
            comps.queryItems = queryItems
            guard let wsURL = comps.url else { throw APIError.invalidURL }

            var wsRequest = URLRequest(url: wsURL)
            if let apiKey = headers["X-API-Key"], !apiKey.isEmpty {
                wsRequest.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
            }
            let ws = s.webSocketTask(with: wsRequest)
            await MainActor.run {
                self.wsTask = ws
                ws.resume()
                self.isConnected = true
                self.append("Connected — \(shell)", kind: .system)
                self.receiveWebSocket(parseDockhandJSON: false)
            }
        } catch {
            if !Task.isCancelled {
                await MainActor.run {
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func receiveWebSocket(parseDockhandJSON: Bool) {
        wsTask?.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    let text: String
                    switch message {
                    case .string(let s): text = s
                    case .data(let d):   text = String(decoding: d, as: UTF8.self)
                    @unknown default:    text = ""
                    }
                    self.handleIncomingWebSocket(text, parseDockhandJSON: parseDockhandJSON)
                    self.receiveWebSocket(parseDockhandJSON: parseDockhandJSON)
                case .failure(let error):
                    guard self.wsTask != nil else { return }
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleIncomingWebSocket(_ text: String, parseDockhandJSON: Bool) {
        let raw: String
        if parseDockhandJSON,
           let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = obj["data"] as? String {
            raw = payload
        } else {
            raw = text
        }
        append(ANSISanitizer.strip(raw), kind: .output)
    }

    // MARK: Docker Engine Exec HTTP Hijack (Network.framework)

    private func startDockerHijack(
        execCreateURL: URL,
        execStartPathPrefix: String,
        clientIdentityData: Data?,
        clientIdentityPassphrase: String?,
        shell: String
    ) async {
        do {
            let s = makeSession(
                clientIdentityData: clientIdentityData,
                clientIdentityPassphrase: clientIdentityPassphrase
            )
            await MainActor.run { self.session = s }

            let execID = try await createExecInstance(
                at: execCreateURL,
                shell: shell,
                headers: [:],
                using: s
            )
            if Task.isCancelled { return }

            guard let base = server.baseURL,
                  let host = base.host else {
                throw APIError.invalidURL
            }
            let isTLS = base.scheme?.lowercased() == "https"
            let portValue = UInt16(base.port ?? (isTLS ? 443 : 80))
            guard let nwPort = NWEndpoint.Port(rawValue: portValue) else {
                throw APIError.invalidURL
            }

            let startURL = try DockerEngineWire.buildURL(
                base: base,
                pathPrefix: execStartPathPrefix,
                path: "/exec/\(Endpoint.seg(execID))/start"
            )
            var components = URLComponents(url: startURL, resolvingAgainstBaseURL: false)
            let requestPath = components?.percentEncodedPath ?? "/exec/\(Endpoint.seg(execID))/start"
            components = nil
            let hostHeader = base.port.map { "\(host):\($0)" } ?? host

            let bodyData = Data("{\"Detach\":false,\"Tty\":true}".utf8)
            let rawRequest = [
                "POST \(requestPath) HTTP/1.1",
                "Host: \(hostHeader)",
                "Content-Type: application/json",
                "Connection: Upgrade",
                "Upgrade: tcp",
                "Content-Length: \(bodyData.count)",
                "",
                ""
            ].joined(separator: "\r\n")
            var requestData = Data(rawRequest.utf8)
            requestData.append(bodyData)

            let parameters = makeNWParameters(
                useTLS: isTLS,
                clientIdentityData: clientIdentityData,
                clientIdentityPassphrase: clientIdentityPassphrase ?? ""
            )
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
            await MainActor.run { self.hijackConnection = connection }

            var sentRequest = false
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    guard !sentRequest else { return }
                    sentRequest = true
                    connection.send(content: requestData, completion: .contentProcessed { error in
                        if let error {
                            Task { @MainActor in
                                self.isConnected = false
                                self.errorMessage = error.localizedDescription
                            }
                            return
                        }
                        self.receiveHijackHeader(on: connection, shell: shell, buffer: Data())
                    })
                case .failed(let error):
                    Task { @MainActor in
                        self.isConnected = false
                        self.errorMessage = error.localizedDescription
                    }
                case .cancelled:
                    Task { @MainActor in
                        self.isConnected = false
                    }
                default:
                    break
                }
            }
            connection.start(queue: hijackQueue)
        } catch {
            if !Task.isCancelled {
                await MainActor.run {
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func receiveHijackHeader(on connection: NWConnection, shell: String, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                Task { @MainActor in
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
                return
            }

            var accumulated = buffer
            if let data { accumulated.append(data) }

            let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // "\r\n\r\n"
            if let range = accumulated.range(of: separator) {
                let headerData = accumulated[..<range.lowerBound]
                let trailing = Data(accumulated[range.upperBound...])
                let headerText = String(decoding: headerData, as: UTF8.self)
                let statusLine = headerText.split(separator: "\r\n").first.map(String.init) ?? ""
                let upgraded = statusLine.contains(" 101 ") || statusLine.hasSuffix(" 101")
                    || statusLine.contains(" 200 ") || statusLine.hasSuffix(" 200")

                if !upgraded {
                    connection.cancel()
                    Task { @MainActor in
                        self.isConnected = false
                        self.errorMessage = "Exec hijack failed: \(statusLine.isEmpty ? "invalid response" : statusLine)"
                    }
                    return
                }

                Task { @MainActor in
                    self.isConnected = true
                    self.append("Connected — \(shell)", kind: .system)
                    if !trailing.isEmpty {
                        self.append(ANSISanitizer.strip(String(decoding: trailing, as: UTF8.self)), kind: .output)
                    }
                }
                self.receiveHijackBody(on: connection)
                return
            }

            if isComplete {
                Task { @MainActor in
                    self.isConnected = false
                    self.errorMessage = "Exec connection closed before upgrade completed."
                }
                return
            }

            self.receiveHijackHeader(on: connection, shell: shell, buffer: accumulated)
        }
    }

    private func receiveHijackBody(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                let chunk = ANSISanitizer.strip(String(decoding: data, as: UTF8.self))
                Task { @MainActor in
                    self.append(chunk, kind: .output)
                }
            }
            if let error {
                Task { @MainActor in
                    guard self.hijackConnection != nil else { return }
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
                return
            }
            if isComplete {
                Task { @MainActor in self.isConnected = false }
                return
            }
            self.receiveHijackBody(on: connection)
        }
    }

    private func makeNWParameters(
        useTLS: Bool,
        clientIdentityData: Data?,
        clientIdentityPassphrase: String
    ) -> NWParameters {
        guard useTLS else { return .tcp }
        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions

        if let clientIdentityData, !clientIdentityData.isEmpty,
           let (identity, chain) = PinningTLSDelegate.loadClientIdentity(
               from: clientIdentityData,
               passphrase: clientIdentityPassphrase
           ) {
            let secIdentity = chain.isEmpty
                ? sec_identity_create(identity)
                : sec_identity_create_with_certificates(identity, chain as CFArray)
            if let secIdentity {
                sec_protocol_options_set_local_identity(secOptions, secIdentity)
            }
        }

        let pinned = PinningTLSDelegate.certificates(fromPEM: server.pinnedCertificatePEM)
        let allowInsecure = server.allowInsecureTLS
        if !pinned.isEmpty || allowInsecure {
            sec_protocol_options_set_verify_block(secOptions, { _, secTrust, completion in
                if !pinned.isEmpty {
                    let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
                    SecTrustSetAnchorCertificates(trust, pinned as CFArray)
                    SecTrustSetAnchorCertificatesOnly(trust, true)
                    completion(SecTrustEvaluateWithError(trust, nil))
                } else {
                    completion(allowInsecure)
                }
            }, hijackQueue)
        }

        return NWParameters(tls: tlsOptions, tcp: .init())
    }

    // MARK: Shared exec create call

    private func createExecInstance(
        at url: URL,
        shell: String,
        headers: [String: String],
        using session: URLSession
    ) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "AttachStdin": true,
            "AttachStdout": true,
            "AttachStderr": true,
            "Tty": true,
            "Cmd": [shell]
        ])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = DockerEngineWire.extractErrorMessage(from: data)
            throw APIError.http(http.statusCode, msg)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let execID = (obj["Id"] ?? obj["id"]) as? String, !execID.isEmpty else {
            throw APIError.decoding("Exec creation response missing Id.")
        }
        return execID
    }

    // MARK: Output buffer

    private func append(_ text: String, kind: TerminalLine.Kind) {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(raw)
            if s.isEmpty && kind == .output { continue }
            lines.append(TerminalLine(text: s, kind: kind))
        }
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
    }

    // MARK: Demo shell

    private func startDemo(shell: String) {
        isConnected = true
        append("Connected — \(shell) (demo)", kind: .system)
        append("Try: ls -la, whoami, ps, df -h, env, cat /etc/os-release", kind: .system)
    }

    private func demoRespond(to command: String) {
        let cmd = command.split(separator: " ").first.map(String.init) ?? ""
        let response: String
        switch cmd {
        case "ls":
            response = command.contains("-l")
                ? "drwxr-xr-x  1 root root 4096 Dec 16 12:04 app\ndrwxr-xr-x  1 root root 4096 Dec 14 08:11 config\ndrwxr-xr-x  1 root root 4096 Dec 16 14:30 data"
                : "app  bin  config  data  etc  lib  proc  run  srv  tmp  usr  var"
        case "whoami":
            response = "root"
        case "pwd":
            response = "/app"
        case "ps":
            response = "PID   USER     TIME  COMMAND\n  1   root     0:04  /usr/local/bin/entrypoint\n 23   root     0:11  ocis server"
        case "df":
            response = "Filesystem      Size  Used Avail Use% Mounted on\noverlay         450G  142G  285G  34% /\n/dev/nvme0n1p2  1.8T  612G  1.1T  36% /data"
        case "env":
            response = "TZ=America/New_York\nOCIS_URL=https://cloud.homelab.lan\nLOG_LEVEL=info"
        case "cat":
            response = command.contains("os-release")
                ? "PRETTY_NAME=\"Debian GNU/Linux 12 (bookworm)\"\nID=debian\nVERSION_ID=\"12\""
                : "cat: \(command.dropFirst(4)): No such file or directory"
        case "echo":
            response = String(command.dropFirst(5))
        case "uname":
            response = "Linux 6.6.15-homelab x86_64 GNU/Linux"
        case "exit":
            response = "logout"
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                self.stop()
            }
        default:
            response = "sh: \(cmd): command not found"
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(110))
            self.append(response, kind: .output)
        }
    }
}
