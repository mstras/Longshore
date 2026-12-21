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
// Aligned to the Dockhand REST API (verified against Dockhand v1.0.58+).
// Enable FEAT_API_DOCS=true on your instance and browse `<host>/api/docs` for
// the authoritative OpenAPI spec. This struct is the single place to adjust paths.

struct Endpoint {
    let path: String
    let method: String
    var query: [URLQueryItem] = []

    private static func env(_ e: String) -> [URLQueryItem] { [URLQueryItem(name: "env", value: e)] }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#[]@")
        return set
    }()

    /// Percent-encodes one dynamic path segment so reserved characters cannot
    /// alter the request path. Assigned via `percentEncodedPath`.
    static func seg(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? s
    }

    static func session()  -> Endpoint { .init(path: "/api/auth/session", method: "GET") }
    static func login()    -> Endpoint { .init(path: "/api/auth/login", method: "POST") }
    static func logout()   -> Endpoint { .init(path: "/api/auth/logout", method: "POST") }
    static func environments() -> Endpoint { .init(path: "/api/environments", method: "GET") }

    static func systemInfo(_ e: String) -> Endpoint { .init(path: "/api/system/info", method: "GET", query: env(e)) }
    static func systemPrune(_ e: String) -> Endpoint { .init(path: "/api/system/prune", method: "POST", query: env(e)) }

    static func containers(_ e: String) -> Endpoint { .init(path: "/api/containers", method: "GET", query: env(e) + [.init(name: "all", value: "true")]) }
    static func containerStats(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/stats", method: "GET", query: env(e)) }
    static func containerInspect(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/inspect", method: "GET", query: env(e)) }
    static func containerAction(_ e: String, _ id: String, _ action: ContainerAction) -> Endpoint {
        if action == .remove {
            return .init(path: "/api/containers/\(seg(id))", method: "DELETE", query: env(e))
        }
        return .init(path: "/api/containers/\(seg(id))/\(action.rawValue)", method: "PATCH", query: env(e))
    }
    static func createContainer(_ e: String) -> Endpoint { .init(path: "/api/containers", method: "POST", query: env(e)) }

    static func images(_ e: String) -> Endpoint { .init(path: "/api/images", method: "GET", query: env(e)) }
    static func pullImage(_ e: String) -> Endpoint { .init(path: "/api/images/pull", method: "POST", query: env(e)) }
    static func removeImage(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/images/\(seg(id))", method: "DELETE", query: env(e)) }
    static func pruneImages(_ e: String) -> Endpoint { .init(path: "/api/images/prune", method: "POST", query: env(e)) }

    static func volumes(_ e: String) -> Endpoint { .init(path: "/api/volumes", method: "GET", query: env(e)) }
    static func removeVolume(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/volumes/\(seg(name))", method: "DELETE", query: env(e)) }
    static func pruneVolumes(_ e: String) -> Endpoint { .init(path: "/api/volumes/prune", method: "POST", query: env(e)) }

    static func networks(_ e: String) -> Endpoint { .init(path: "/api/networks", method: "GET", query: env(e)) }
    static func removeNetwork(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/networks/\(seg(id))", method: "DELETE", query: env(e)) }

    static func stacks(_ e: String) -> Endpoint { .init(path: "/api/stacks", method: "GET", query: env(e)) }
    static func stackCompose(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/stacks/\(seg(name))/compose", method: "GET", query: env(e)) }
    static func updateStackCompose(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/stacks/\(seg(name))/compose", method: "PUT", query: env(e)) }
    static func stackAction(_ e: String, _ name: String, action: String) -> Endpoint {
        .init(path: "/api/stacks/\(seg(name))/\(seg(action))", method: "POST", query: env(e))
    }

    static func dashboardMetrics(_ e: String) -> Endpoint { .init(path: "/api/dashboard/metrics/\(seg(e))", method: "GET") }

    static func checkUpdates(_ e: String) -> Endpoint { .init(path: "/api/containers/check-updates", method: "POST", query: env(e)) }
    static func updateContainer(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/update", method: "POST", query: env(e)) }
    static func updateAll(_ e: String) -> Endpoint { .init(path: "/api/containers/update", method: "POST", query: env(e)) }

    static func logsWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/logs" }
    static func execWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/terminal" }
}

// MARK: - Serialized re-auth coordinator

/// Prevents concurrent 401 responses from triggering a login stampede against
/// `/api/auth/login` (which would hit Dockhand's login rate limiter).
private actor ReauthGate {
    private var inflight: Task<Void, Error>?

    func run(_ login: @escaping @Sendable () async throws -> Void) async throws {
        if let existing = inflight {
            return try await existing.value
        }
        let task = Task { try await login() }
        inflight = task
        defer { inflight = nil }
        try await task.value
    }
}

// MARK: - API Client

final class APIClient: @unchecked Sendable {
    let server: Server
    private let session: URLSession
    /// Secret for API-token or credential auth. Uses `secretOverride` when
    /// testing an unsaved server so Keychain is never mutated prematurely.
    private let secretOverride: String?
    private let token: String?
    private let reauthGate = ReauthGate()

    /// When true, the client serves bundled sample data and performs no network I/O.
    let isDemo: Bool

    init(server: Server, demo: Bool = false, secretOverride: String? = nil) {
        self.server = server
        self.isDemo = demo
        self.secretOverride = secretOverride
        let resolvedSecret = secretOverride ?? KeychainStore.secret(for: server.id)
        self.token = server.authMethod == .apiToken ? resolvedSecret : nil

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = true
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared

        self.session = NetworkSession.make(config, server: server)
    }

    deinit {
        // Release the strong reference URLSession holds to PinningTLSDelegate.
        session.finishTasksAndInvalidate()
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
        let basePath = comps.percentEncodedPath
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        comps.percentEncodedPath = trimmed + endpoint.path
        if !endpoint.query.isEmpty { comps.queryItems = endpoint.query }
        guard let url = comps.url else { throw APIError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = endpoint.method
        req.httpShouldHandleCookies = true
        req.setValue("application/json", forHTTPHeaderField: "Accept")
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
    private func send(_ endpoint: Endpoint, body: Data? = nil, allowReauth: Bool = true) async throws -> Data {
        let request = try makeRequest(endpoint, body: body)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.transport("No HTTP response.")
            }
            switch http.statusCode {
            case 200..<300:
                return data
            case 401:
                // For cookie-based credential sessions, automatically establish
                // or renew the session cookie once and retry the original call.
                if allowReauth && server.authMethod == .credentials && endpoint.path != "/api/auth/login" {
                    try await reauthGate.run { [self] in
                        try await self.loginWithCredentials()
                    }
                    return try await send(endpoint, body: body, allowReauth: false)
                }
                throw APIError.notAuthenticated
            case 403:
                throw APIError.notAuthenticated
            case 429:
                throw APIError.rateLimited
            default:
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

    private func loginWithCredentials() async throws {
        let password = secretOverride ?? KeychainStore.secret(for: server.id) ?? ""
        let payload = try JSONSerialization.data(withJSONObject: [
            "username": server.username, "password": password
        ])
        _ = try await send(.login(), body: payload, allowReauth: false)
    }

    /// Validates the connection. Credential auth exchanges username/password for
    /// a session cookie; token auth verifies the token against a session probe.
    func authenticate() async throws {
        if isDemo { return }
        switch server.authMethod {
        case .apiToken:
            _ = try await send(.session(), allowReauth: false)
        case .credentials:
            try await loginWithCredentials()
        }
    }

    func logout() async throws {
        if isDemo { return }
        try await send(.logout(), allowReauth: false)
    }

    // MARK: Environments & System

    func environments() async throws -> [DockerEnvironment] {
        if isDemo { return SampleData.environments }
        return try decode([DockerEnvironment].self, from: await send(.environments()))
    }

    func systemInfo() async throws -> SystemInfo {
        if isDemo { return SampleData.systemInfo(for: environmentID) }
        do { return try decode(SystemInfo.self, from: await send(.systemInfo(environmentID))) }
        catch {
            return SystemInfo(containersRunning: 0, containersStopped: 0, imagesCount: 0,
                              cpuCount: 0, memTotalBytes: 0, dockerVersion: nil, osName: nil)
        }
    }

    func systemPrune() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 318_000_000, removedCount: 4) }
        let data = try await send(.systemPrune(environmentID))
        return Self.parsePruneSummary(from: data)
    }

    // MARK: Containers

    func containers() async throws -> [DockerContainer] {
        if isDemo { return SampleData.containers(for: environmentID) }
        return try decode([DockerContainer].self, from: await send(.containers(environmentID)))
    }

    func stats(for id: String) async throws -> ContainerStats {
        if isDemo { return SampleData.randomStats(for: id) }
        return try decode(ContainerStats.self, from: await send(.containerStats(environmentID, id)))
    }

    func inspectContainer(id: String) async throws -> ContainerInspect? {
        if isDemo { return SampleData.inspect(for: id) }
        let data = try await send(.containerInspect(environmentID, id))
        return ContainerInspect.parse(from: data)
    }

    func perform(_ action: ContainerAction, on id: String) async throws {
        if isDemo { return }
        try await send(.containerAction(environmentID, id, action))
    }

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

    // MARK: Images

    func images() async throws -> [DockerImage] {
        if isDemo { return SampleData.images }
        return try decode([DockerImage].self, from: await send(.images(environmentID)))
    }

    func pullImage(_ reference: String) async throws {
        if isDemo {
            try? await Task.sleep(for: .milliseconds(600))
            return
        }
        let payload = try JSONSerialization.data(withJSONObject: ["image": reference.trimmingCharacters(in: .whitespaces)])
        try await send(.pullImage(environmentID), body: payload)
    }

    func removeImage(id: String) async throws {
        if isDemo { return }
        try await send(.removeImage(environmentID, id))
    }

    func pruneImages() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 96_000_000, removedCount: 1) }
        let data = try await send(.pruneImages(environmentID))
        return Self.parsePruneSummary(from: data)
    }

    // MARK: Volumes & Networks

    func volumes() async throws -> [DockerVolume] {
        if isDemo { return SampleData.volumes }
        return try decode([DockerVolume].self, from: await send(.volumes(environmentID)))
    }

    func removeVolume(name: String) async throws {
        if isDemo { return }
        try await send(.removeVolume(environmentID, name))
    }

    func pruneVolumes() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 42_000_000, removedCount: 1) }
        let data = try await send(.pruneVolumes(environmentID))
        return Self.parsePruneSummary(from: data)
    }

    func networks() async throws -> [DockerNetwork] {
        if isDemo { return SampleData.networks }
        return try decode([DockerNetwork].self, from: await send(.networks(environmentID)))
    }

    func removeNetwork(id: String) async throws {
        if isDemo { return }
        try await send(.removeNetwork(environmentID, id))
    }

    // MARK: Stacks

    func stacks() async throws -> [ComposeStack] {
        if isDemo { return SampleData.stacks(for: environmentID) }
        return try decode([ComposeStack].self, from: await send(.stacks(environmentID)))
    }

    func setStack(_ name: String, running: Bool) async throws {
        if isDemo { return }
        try await send(.stackAction(environmentID, name, action: running ? "start" : "stop"))
    }

    func restartStack(_ name: String) async throws {
        if isDemo { return }
        try await send(.stackAction(environmentID, name, action: "restart"))
    }

    func updateStack(_ name: String) async throws {
        if isDemo { return }
        try await send(.stackAction(environmentID, name, action: "update"))
    }

    func stackCompose(name: String) async throws -> String {
        if isDemo { return SampleData.composeYAML(for: name) }
        let data = try await send(.stackCompose(environmentID, name))
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let yaml = (obj["compose"] ?? obj["content"] ?? obj["yaml"]) as? String {
            return yaml
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func saveStackCompose(name: String, yaml: String) async throws {
        if isDemo { return }
        let payload = try JSONSerialization.data(withJSONObject: ["compose": yaml, "content": yaml])
        try await send(.updateStackCompose(environmentID, name), body: payload)
    }

    // MARK: Live host usage (bounded concurrency)

    /// Aggregates CPU% and memory from per-container stats with bounded
    /// concurrency (at most 6 in-flight requests) so large hosts don't stall.
    func hostUsage(running: [String]) async throws -> HostUsage {
        if isDemo {
            return SampleData.hostUsage(for: environmentID)
        }
        var cpu = 0.0, memUsed = 0.0, memTotal = 0.0
        var perCPU: [String: Double] = [:]
        let maxConcurrent = 6

        await withTaskGroup(of: (String, ContainerStats?).self) { group in
            var index = 0
            let initial = min(maxConcurrent, running.count)
            while index < initial {
                let id = running[index]
                index += 1
                group.addTask { (id, try? await self.stats(for: id)) }
            }

            for await (id, stats) in group {
                if let stats {
                    cpu += stats.cpuPercent
                    memUsed += stats.memUsageBytes
                    memTotal = max(memTotal, stats.memLimitBytes)
                    perCPU[id] = stats.cpuPercent
                }
                if index < running.count {
                    let nextID = running[index]
                    index += 1
                    group.addTask { (nextID, try? await self.stats(for: nextID)) }
                }
            }
        }
        return HostUsage(cpuPercent: cpu, memUsedBytes: memUsed, memTotalBytes: memTotal, perContainerCPU: perCPU)
    }

    // MARK: Updates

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

    // MARK: Helpers

    private static func parsePruneSummary(from data: Data) -> PruneSummary {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return PruneSummary(reclaimedBytes: 0, removedCount: 0)
        }
        let bytes = (obj["SpaceReclaimed"] ?? obj["spaceReclaimed"] ?? obj["reclaimed"]) as? Double
            ?? Double((obj["SpaceReclaimed"] ?? obj["spaceReclaimed"] ?? 0) as? Int ?? 0)
        let deleted = (obj["ImagesDeleted"] ?? obj["VolumesDeleted"] ?? obj["deleted"]) as? [Any]
        let count = deleted?.count ?? (obj["count"] as? Int ?? 0)
        return PruneSummary(reclaimedBytes: bytes, removedCount: count)
    }
}

// MARK: - TLS handling (certificate pinning, with opt-in blanket bypass)

enum NetworkSession {
    static func make(_ config: URLSessionConfiguration, server: Server) -> URLSession {
        if server.pinnedCertificatePEM.isEmpty && !server.allowInsecureTLS {
            return URLSession(configuration: config)
        }
        let delegate = PinningTLSDelegate(pinnedPEM: server.pinnedCertificatePEM,
                                          allowInsecure: server.allowInsecureTLS)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
}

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
