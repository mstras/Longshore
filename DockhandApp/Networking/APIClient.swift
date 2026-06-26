import Foundation

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL
    case notAuthenticated
    case http(Int, String?)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:            return "The server URL is invalid."
        case .notAuthenticated:      return "Authentication failed. Check your token or credentials."
        case .http(let code, let m): return "Server returned \(code).\(m.map { " \($0)" } ?? "")"
        case .decoding(let m):       return "Couldn't read the server response. \(m)"
        case .transport(let m):      return m
        }
    }
}

// MARK: - Endpoints
//
// IMPORTANT: These paths are the single place to adapt the app to the real
// Dockhand API. Dockhand exposes a REST + WebSocket API; the exact route names
// below are best-effort and should be confirmed against your instance
// (browser dev-tools "Network" tab on the web UI is the quickest way).
// Change them here only — nothing else in the app hardcodes a path.

struct Endpoint {
    let path: String
    let method: String
    var query: [URLQueryItem] = []

    static func login()                                  -> Endpoint { .init(path: "/api/auth/login", method: "POST") }
    static func currentUser()                            -> Endpoint { .init(path: "/api/auth/me", method: "GET") }
    static func environments()                           -> Endpoint { .init(path: "/api/environments", method: "GET") }

    static func systemInfo(_ env: String)                -> Endpoint { .init(path: "/api/environments/\(env)/system/info", method: "GET") }
    static func containers(_ env: String)                -> Endpoint { .init(path: "/api/environments/\(env)/containers", method: "GET", query: [.init(name: "all", value: "true")]) }
    static func containerStats(_ env: String, _ id: String) -> Endpoint { .init(path: "/api/environments/\(env)/containers/\(id)/stats", method: "GET") }
    static func containerInspect(_ env: String, _ id: String) -> Endpoint { .init(path: "/api/environments/\(env)/containers/\(id)/inspect", method: "GET") }
    static func containerAction(_ env: String, _ id: String, _ action: ContainerAction) -> Endpoint {
        let verb = action == .remove ? "DELETE" : "POST"
        return .init(path: "/api/environments/\(env)/containers/\(id)/\(action.rawValue)", method: verb)
    }

    static func images(_ env: String)                    -> Endpoint { .init(path: "/api/environments/\(env)/images", method: "GET") }
    static func volumes(_ env: String)                   -> Endpoint { .init(path: "/api/environments/\(env)/volumes", method: "GET") }
    static func networks(_ env: String)                  -> Endpoint { .init(path: "/api/environments/\(env)/networks", method: "GET") }

    static func stacks(_ env: String)                    -> Endpoint { .init(path: "/api/environments/\(env)/stacks", method: "GET") }
    static func stackAction(_ env: String, _ id: String, start: Bool) -> Endpoint {
        .init(path: "/api/environments/\(env)/stacks/\(id)/\(start ? "start" : "stop")", method: "POST")
    }

    static func createContainer(_ env: String)           -> Endpoint { .init(path: "/api/environments/\(env)/containers/create", method: "POST") }

    /// WebSocket path for live container logs (relative to ws(s)://host).
    static func logsWebSocketPath(_ env: String, _ id: String) -> String {
        "/api/environments/\(env)/containers/\(id)/logs"
    }

    /// WebSocket path for an interactive exec/terminal session.
    static func execWebSocketPath(_ env: String, _ id: String) -> String {
        "/api/environments/\(env)/containers/\(id)/exec"
    }
}

// MARK: - API Client

final class APIClient: @unchecked Sendable {
    let server: Server
    private let session: URLSession
    private var token: String?

    /// When true, the client serves bundled sample data and performs no network I/O.
    let isDemo: Bool

    init(server: Server, demo: Bool = false) {
        self.server = server
        self.isDemo = demo
        self.token = server.authMethod == .apiToken ? KeychainStore.secret(for: server.id) : nil

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = true
        if server.allowInsecureTLS {
            self.session = URLSession(configuration: config,
                                      delegate: InsecureTLSDelegate(),
                                      delegateQueue: nil)
        } else {
            self.session = URLSession(configuration: config)
        }
    }

    var environmentID: String {
        server.selectedEnvironmentID.isEmpty ? "local" : server.selectedEnvironmentID
    }

    // MARK: Request building

    private func makeRequest(_ endpoint: Endpoint, body: Data? = nil) throws -> URLRequest {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        comps.path = (comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path) + endpoint.path
        if !endpoint.query.isEmpty { comps.queryItems = endpoint.query }
        guard let url = comps.url else { throw APIError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = endpoint.method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            // Some self-hosted tools also accept a custom header; harmless to send.
            req.setValue(token, forHTTPHeaderField: "X-Api-Key")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @discardableResult
    private func send(_ endpoint: Endpoint, body: Data? = nil) async throws -> Data {
        let request = try makeRequest(endpoint, body: body)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.transport("No HTTP response.")
            }
            switch http.statusCode {
            case 200..<300: return data
            case 401, 403:  throw APIError.notAuthenticated
            default:
                let msg = String(data: data, encoding: .utf8)?.prefix(200)
                throw APIError.http(http.statusCode, msg.map(String.init))
            }
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do { return try decoder.decode(T.self, from: data) }
        catch {
            // Retry with ISO-8601 dates before giving up (APIs differ).
            decoder.dateDecodingStrategy = .iso8601
            if let value = try? decoder.decode(T.self, from: data) { return value }
            throw APIError.decoding(String(describing: error))
        }
    }

    // MARK: Auth

    /// Validates the connection. For credential auth, exchanges username/password for a token.
    func authenticate() async throws {
        if isDemo { return }
        switch server.authMethod {
        case .apiToken:
            // A lightweight call confirms the token is accepted.
            _ = try await send(.currentUser())
        case .credentials:
            let password = KeychainStore.secret(for: server.id) ?? ""
            let payload = try JSONSerialization.data(withJSONObject: [
                "username": server.username, "password": password
            ])
            let data = try await send(.login(), body: payload)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let t = (obj["token"] ?? obj["accessToken"] ?? obj["jwt"]) as? String {
                self.token = t
            } else {
                throw APIError.notAuthenticated
            }
        }
    }

    // MARK: Resources

    func environments() async throws -> [DockerEnvironment] {
        if isDemo { return SampleData.environments }
        return try decode([DockerEnvironment].self, from: await send(.environments()))
    }

    func systemInfo() async throws -> SystemInfo {
        if isDemo { return SampleData.systemInfo }
        return try decode(SystemInfo.self, from: await send(.systemInfo(environmentID)))
    }

    func containers() async throws -> [DockerContainer] {
        if isDemo { return SampleData.containers }
        return try decode([DockerContainer].self, from: await send(.containers(environmentID)))
    }

    func stats(for id: String) async throws -> ContainerStats {
        if isDemo { return SampleData.randomStats() }
        return try decode(ContainerStats.self, from: await send(.containerStats(environmentID, id)))
    }

    func perform(_ action: ContainerAction, on id: String) async throws {
        if isDemo { return }
        try await send(.containerAction(environmentID, id, action))
    }

    func images() async throws -> [DockerImage] {
        if isDemo { return SampleData.images }
        return try decode([DockerImage].self, from: await send(.images(environmentID)))
    }

    func volumes() async throws -> [DockerVolume] {
        if isDemo { return SampleData.volumes }
        return try decode([DockerVolume].self, from: await send(.volumes(environmentID)))
    }

    func networks() async throws -> [DockerNetwork] {
        if isDemo { return SampleData.networks }
        return try decode([DockerNetwork].self, from: await send(.networks(environmentID)))
    }

    func stacks() async throws -> [ComposeStack] {
        if isDemo { return SampleData.stacks }
        return try decode([ComposeStack].self, from: await send(.stacks(environmentID)))
    }

    func setStack(_ id: String, running: Bool) async throws {
        if isDemo { return }
        try await send(.stackAction(environmentID, id, start: running))
    }

    // MARK: Create

    /// Creates a container from a user spec. Returns the new container id when available.
    @discardableResult
    func createContainer(_ spec: ContainerSpec) async throws -> String? {
        if isDemo { return "demo-\(UUID().uuidString.prefix(12))" }
        let body = try JSONSerialization.data(withJSONObject: spec.asPayload())
        let data = try await send(.createContainer(environmentID), body: body)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (obj["Id"] ?? obj["id"]) as? String
        }
        return nil
    }

    // MARK: Logs

    func makeLogStream(containerID: String) -> LogStream {
        LogStream(server: server,
                  path: Endpoint.logsWebSocketPath(environmentID, containerID),
                  token: token,
                  demo: isDemo)
    }

    // MARK: Exec / terminal

    func makeExecStream(containerID: String) -> ExecStream {
        ExecStream(server: server,
                   path: Endpoint.execWebSocketPath(environmentID, containerID),
                   token: token,
                   demo: isDemo)
    }
}

// MARK: - Insecure TLS (opt-in, for self-signed homelab certs)

private final class InsecureTLSDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
