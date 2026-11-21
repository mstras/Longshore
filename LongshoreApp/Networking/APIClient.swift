import Foundation

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL
    case notAuthenticated
    case rateLimited
    case http(Int, String?)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:            return "The server URL is invalid."
        case .notAuthenticated:      return "Authentication failed. Check your username/password or API token."
        case .rateLimited:           return "Too many login attempts. Wait a minute and try again."
        case .http(let code, let m): return "Server returned \(code).\(m.map { " \($0)" } ?? "")"
        case .decoding(let m):       return "Couldn't read the server response. \(m)"
        case .transport(let m):      return m
        }
    }
}

// MARK: - Endpoints
//
// Aligned to the Dockhand REST API (verified against Dockhand v1.0.58, Nov 2026).
// Dockhand now ships an OpenAPI spec you can enable on your instance with
// FEAT_API_DOCS=true and browse at `<host>/api/docs` — the authoritative source
// if any path drifts. Key conventions:
//   • Served from the same host on the `/api` path.
//   • The Docker host (environment) is selected with a `?env=<id>` QUERY param.
//     With Hawser, one Dockhand instance manages several hosts; env=1 is the
//     local daemon and additional Hawser hosts get their own ids.
//   • Auth is session-cookie based: POST /api/auth/login sets a `session`
//     cookie that URLSession then sends automatically on every request.
//     (OIDC/passkey sign-in on the server side still yields the same cookie.)
//
// A few action sub-paths (logs, terminal, system info) aren't individually
// spelled out in the public docs; they follow the same `?env=N` pattern and are
// best-effort. This struct is the single place to adjust any path.

struct Endpoint {
    let path: String
    let method: String
    var query: [URLQueryItem] = []

    private static func env(_ e: String) -> [URLQueryItem] { [URLQueryItem(name: "env", value: e)] }

    /// Characters allowed, unencoded, inside a single path segment. Starts from
    /// the path-allowed set and removes the separators/sub-delimiters that would
    /// otherwise let a value change the path structure.
    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#[]@")
        return set
    }()

    /// Percent-encodes one dynamic path segment (a container id, stack name, or
    /// environment id) so a value containing a reserved character can't alter the
    /// request path. The result is already percent-encoded, so callers assign it
    /// via `percentEncodedPath` (never `.path`, which would re-encode the `%`).
    static func seg(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? s
    }

    static func session()  -> Endpoint { .init(path: "/api/auth/session", method: "GET") }
    static func login()    -> Endpoint { .init(path: "/api/auth/login", method: "POST") }
    static func logout()   -> Endpoint { .init(path: "/api/auth/logout", method: "POST") }
    /// Lists the Docker hosts (environments) this Dockhand instance manages,
    /// including Hawser-connected remotes. Not env-scoped — it returns the set.
    static func environments() -> Endpoint { .init(path: "/api/environments", method: "GET") }

    static func systemInfo(_ e: String) -> Endpoint { .init(path: "/api/system/info", method: "GET", query: env(e)) }
    static func containers(_ e: String) -> Endpoint { .init(path: "/api/containers", method: "GET", query: env(e) + [.init(name: "all", value: "true")]) }
    static func containerStats(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/stats", method: "GET", query: env(e)) }
    static func containerInspect(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/inspect", method: "GET", query: env(e)) }
    static func containerAction(_ e: String, _ id: String, _ action: ContainerAction) -> Endpoint {
        // Lifecycle actions are PATCH /api/containers/{id}/{action}; remove is DELETE /api/containers/{id}.
        if action == .remove {
            return .init(path: "/api/containers/\(seg(id))", method: "DELETE", query: env(e))
        }
        return .init(path: "/api/containers/\(seg(id))/\(action.rawValue)", method: "PATCH", query: env(e))
    }
    static func createContainer(_ e: String) -> Endpoint { .init(path: "/api/containers", method: "POST", query: env(e)) }

    static func images(_ e: String)   -> Endpoint { .init(path: "/api/images", method: "GET", query: env(e)) }
    static func volumes(_ e: String)  -> Endpoint { .init(path: "/api/volumes", method: "GET", query: env(e)) }
    static func networks(_ e: String) -> Endpoint { .init(path: "/api/networks", method: "GET", query: env(e)) }

    static func stacks(_ e: String) -> Endpoint { .init(path: "/api/stacks", method: "GET", query: env(e)) }
    /// Stacks are addressed by NAME, e.g. POST /api/stacks/wordpress/start.
    static func stackAction(_ e: String, _ name: String, start: Bool) -> Endpoint {
        .init(path: "/api/stacks/\(seg(name))/\(start ? "start" : "stop")", method: "POST", query: env(e))
    }

    /// Per-environment live metrics (documented at /api/dashboard/metrics/{envId}).
    static func dashboardMetrics(_ e: String) -> Endpoint { .init(path: "/api/dashboard/metrics/\(seg(e))", method: "GET") }

    // Image-update endpoints. Since v1.0.37 `GET /api/containers/check-updates`
    // lists pending updates and POST triggers a fresh registry scan; after the
    // scan the container list carries the per-container `updateAvailable` flag.
    // Updating a single container from its details view landed in v1.0.50.
    static func checkUpdates(_ e: String) -> Endpoint { .init(path: "/api/containers/check-updates", method: "POST", query: env(e)) }
    static func updateContainer(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/update", method: "POST", query: env(e)) }
    static func updateAll(_ e: String) -> Endpoint { .init(path: "/api/containers/update", method: "POST", query: env(e)) }

    /// SSE/WebSocket path for live container logs (relative to host).
    static func logsWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/logs" }
    /// WebSocket path for the interactive terminal session.
    static func execWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/terminal" }
}

// MARK: - API Client

final class APIClient: @unchecked Sendable {
    let server: Server
    private let session: URLSession
    /// Only used for API-token auth. Credential auth relies on the session cookie.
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
        // Dockhand authenticates with a `session` cookie set by /api/auth/login;
        // make sure URLSession keeps and resends it automatically.
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared

        self.session = NetworkSession.make(config, server: server)
    }

    /// Dockhand environment id. Defaults to "1" (the local Docker daemon).
    var environmentID: String {
        server.selectedEnvironmentID.isEmpty ? "1" : server.selectedEnvironmentID
    }

    // MARK: Request building

    private func makeRequest(_ endpoint: Endpoint, body: Data? = nil) throws -> URLRequest {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        // endpoint.path already percent-encodes its dynamic segments, so assign
        // via percentEncodedPath (plain .path would re-encode the `%`).
        let basePath = comps.percentEncodedPath
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        comps.percentEncodedPath = trimmed + endpoint.path
        if !endpoint.query.isEmpty { comps.queryItems = endpoint.query }
        guard let url = comps.url else { throw APIError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = endpoint.method
        req.httpShouldHandleCookies = true
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // API-token auth: send the dh_ token as a Bearer credential. (Credential
        // auth needs no header — the session cookie is attached automatically.)
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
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
            case 429:       throw APIError.rateLimited
            default:
                // Dockhand returns { "error": "..." } bodies.
                let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                    ?? String(data: data, encoding: .utf8)?.prefix(200).description
                throw APIError.http(http.statusCode, msg)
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
            decoder.dateDecodingStrategy = .iso8601
            if let value = try? decoder.decode(T.self, from: data) { return value }
            throw APIError.decoding(String(describing: error))
        }
    }

    // MARK: Auth

    /// Validates the connection. Credential auth exchanges username/password for
    /// a session cookie; token auth verifies the token against a session probe.
    func authenticate() async throws {
        if isDemo { return }
        switch server.authMethod {
        case .apiToken:
            // A lightweight authenticated call confirms the token is accepted.
            _ = try await send(.session())
        case .credentials:
            let password = KeychainStore.secret(for: server.id) ?? ""
            let payload = try JSONSerialization.data(withJSONObject: [
                "username": server.username, "password": password
            ])
            // Success sets the `session` cookie, captured automatically by URLSession.
            _ = try await send(.login(), body: payload)
        }
    }

    /// Best-effort server-side logout (invalidates the session cookie remotely).
    func logout() async throws {
        if isDemo { return }
        try await send(.logout())
    }

    // MARK: Resources

    func environments() async throws -> [DockerEnvironment] {
        if isDemo { return SampleData.environments }
        return try decode([DockerEnvironment].self, from: await send(.environments()))
    }

    func systemInfo() async throws -> SystemInfo {
        if isDemo { return SampleData.systemInfo }
        // The system-info endpoint isn't in the public API docs; if this path is
        // wrong on your instance it shouldn't break the dashboard, so fall back
        // to an empty summary (the dashboard's counts come from containers()).
        do { return try decode(SystemInfo.self, from: await send(.systemInfo(environmentID))) }
        catch { return SystemInfo(containersRunning: 0, containersStopped: 0, imagesCount: 0,
                                  cpuCount: 0, memTotalBytes: 0, dockerVersion: nil, osName: nil) }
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

    // MARK: Live host usage

    /// Aggregates CPU% and memory from the documented per-container stats.
    /// `running` are the ids of running containers to sample.
    func hostUsage(running: [String]) async throws -> HostUsage {
        if isDemo {
            return HostUsage(cpuPercent: 73, memUsedBytes: 6.2 * 1_073_741_824, memTotalBytes: 16 * 1_073_741_824)
        }
        var cpu = 0.0, memUsed = 0.0, memTotal = 0.0
        try await withThrowingTaskGroup(of: ContainerStats?.self) { group in
            for id in running {
                group.addTask { try? await self.stats(for: id) }
            }
            for try await s in group {
                guard let s else { continue }
                cpu += s.cpuPercent
                memUsed += s.memUsageBytes
                memTotal = max(memTotal, s.memLimitBytes)   // Docker reports host RAM when unconstrained
            }
        }
        return HostUsage(cpuPercent: cpu, memUsedBytes: memUsed, memTotalBytes: memTotal)
    }

    // MARK: Updates

    /// Asks Dockhand to re-check registries for newer images.
    func checkForUpdates() async throws {
        if isDemo { return }
        try await send(.checkUpdates(environmentID))
    }

    func updateContainer(id: String) async throws {
        if isDemo { return }
        try await send(.updateContainer(environmentID, id))
    }

    func updateAllContainers() async throws {
        if isDemo { return }
        try await send(.updateAll(environmentID))
    }

    // MARK: Create

    @discardableResult
    func createContainer(_ spec: ContainerSpec) async throws -> String? {
        if isDemo { return "demo-\(UUID().uuidString.prefix(12))" }
        let body = try JSONSerialization.data(withJSONObject: spec.asPayload())
        let data = try await send(.createContainer(environmentID), body: body)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (obj["id"] ?? obj["Id"]) as? String
        }
        return nil
    }

    // MARK: Logs / Terminal

    func makeLogStream(containerID: String) -> LogStream {
        LogStream(server: server,
                  path: Endpoint.logsWebSocketPath(environmentID, containerID),
                  env: environmentID,
                  token: token,
                  demo: isDemo)
    }

    func makeExecStream(containerID: String) -> ExecStream {
        ExecStream(server: server,
                   path: Endpoint.execWebSocketPath(environmentID, containerID),
                   env: environmentID,
                   token: token,
                   demo: isDemo)
    }
}

// MARK: - TLS handling (certificate pinning, with opt-in blanket bypass)

/// Builds URLSessions with the right TLS posture for a server.
enum NetworkSession {
    static func make(_ config: URLSessionConfiguration, server: Server) -> URLSession {
        // Default system validation needs no delegate.
        if server.pinnedCertificatePEM.isEmpty && !server.allowInsecureTLS {
            return URLSession(configuration: config)
        }
        let delegate = PinningTLSDelegate(pinnedPEM: server.pinnedCertificatePEM,
                                          allowInsecure: server.allowInsecureTLS)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
}

/// Validates the server's TLS chain against a user-pinned certificate when one is
/// provided (the secure path for self-signed servers). Falls back to a blanket
/// "accept any cert" only when `allowInsecure` is explicitly enabled. With neither,
/// it performs normal system validation.
final class PinningTLSDelegate: NSObject, URLSessionDelegate {
    private let pinned: [SecCertificate]
    private let allowInsecure: Bool

    init(pinnedPEM: String, allowInsecure: Bool) {
        self.pinned = PinningTLSDelegate.certificates(fromPEM: pinnedPEM)
        self.allowInsecure = allowInsecure
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if !pinned.isEmpty {
            // Trust ONLY the pinned cert(s) as anchors — rejects any other chain,
            // including a MITM substitute. This is real pinning, not blind accept.
            SecTrustSetAnchorCertificates(trust, pinned as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            if SecTrustEvaluateWithError(trust, nil) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }

        if allowInsecure {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    /// Parses one or more PEM certificate blocks into SecCertificates.
    private static func certificates(fromPEM pem: String) -> [SecCertificate] {
        guard !pem.isEmpty else { return [] }
        var certs: [SecCertificate] = []
        var rest = Substring(pem)
        let begin = "-----BEGIN CERTIFICATE-----"
        let end = "-----END CERTIFICATE-----"
        while let s = rest.range(of: begin), let e = rest.range(of: end), s.upperBound <= e.lowerBound {
            let b64 = rest[s.upperBound..<e.lowerBound]
                .components(separatedBy: .whitespacesAndNewlines).joined()
            if let der = Data(base64Encoded: b64),
               let cert = SecCertificateCreateWithData(nil, der as CFData) {
                certs.append(cert)
            }
            rest = rest[e.upperBound...]
        }
        return certs
    }
}
