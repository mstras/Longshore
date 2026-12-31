import Foundation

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
    static func systemPrune(_ e: String) -> Endpoint { .init(path: "/api/prune/all", method: "POST", query: env(e)) }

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
    static func pruneImages(_ e: String, all: Bool) -> Endpoint {
        var q = env(e)
        if all { q.append(.init(name: "dangling", value: "false")) }  // dangling=false → prune ALL unused
        return .init(path: "/api/prune/images", method: "POST", query: q)
    }

    static func volumes(_ e: String) -> Endpoint { .init(path: "/api/volumes", method: "GET", query: env(e)) }
    static func removeVolume(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/volumes/\(seg(name))", method: "DELETE", query: env(e)) }
    static func pruneVolumes(_ e: String) -> Endpoint { .init(path: "/api/prune/volumes", method: "POST", query: env(e)) }

    static func networks(_ e: String) -> Endpoint { .init(path: "/api/networks", method: "GET", query: env(e)) }
    static func removeNetwork(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/networks/\(seg(id))", method: "DELETE", query: env(e)) }

    static func stacks(_ e: String) -> Endpoint { .init(path: "/api/stacks", method: "GET", query: env(e)) }
    static func stackCompose(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/stacks/\(seg(name))/compose", method: "GET", query: env(e)) }
    static func updateStackCompose(_ e: String, _ name: String) -> Endpoint { .init(path: "/api/stacks/\(seg(name))/compose", method: "PUT", query: env(e)) }
    static func stackAction(_ e: String, _ name: String, action: String) -> Endpoint {
        .init(path: "/api/stacks/\(seg(name))/\(seg(action))", method: "POST", query: env(e))
    }

    static func dashboardStats() -> Endpoint { .init(path: "/api/dashboard/stats", method: "GET") }
    static func dashboardStatsStream() -> Endpoint { .init(path: "/api/dashboard/stats/stream", method: "GET") }
    static func hostInfo(_ e: String) -> Endpoint { .init(path: "/api/host", method: "GET", query: env(e)) }
    static func containerStatsAll(_ e: String) -> Endpoint { .init(path: "/api/containers/stats", method: "GET", query: env(e)) }

    static func checkUpdates(_ e: String) -> Endpoint { .init(path: "/api/containers/check-updates", method: "POST", query: env(e)) }
    static func pendingUpdates(_ e: String) -> Endpoint { .init(path: "/api/containers/pending-updates", method: "GET", query: env(e)) }
    static func updateContainer(_ e: String, _ id: String) -> Endpoint { .init(path: "/api/containers/\(seg(id))/update", method: "POST", query: env(e)) }
    static func updateAll(_ e: String) -> Endpoint { .init(path: "/api/containers/batch-update", method: "POST", query: env(e)) }

    static func logsWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/logs" }
    static func execWebSocketPath(_ e: String, _ id: String) -> String { "/api/containers/\(seg(id))/terminal" }
}

// MARK: - Demo mutation tracker

private actor DemoMutations {
    private var updatedContainerIDs: Set<String> = []
    private var prunedImageIDs: Set<String> = []

    func markContainerUpdated(_ id: String) {
        updatedContainerIDs.insert(id)
    }

    func markContainersUpdated(_ ids: [String]) {
        updatedContainerIDs.formUnion(ids)
    }

    func isContainerUpdated(_ id: String) -> Bool {
        updatedContainerIDs.contains(id)
    }

    func markImagesPruned(_ ids: [String]) {
        prunedImageIDs.formUnion(ids)
    }

    func isImagePruned(_ id: String) -> Bool {
        prunedImageIDs.contains(id)
    }
}

// MARK: - Host CPU cache (core count doesn't change per environment)

private actor HostCPUCache {
    private var countsByEnv: [String: Int] = [:]

    func value(for envID: String) -> Int? {
        countsByEnv[envID]
    }

    func set(_ count: Int, for envID: String) {
        countsByEnv[envID] = count
    }
}

// MARK: - API Client

final class APIClient: ContainerBackend, @unchecked Sendable {
    let server: Server
    let capabilities: BackendCapabilities = .dockhand
    private let session: URLSession
    /// Secret for API-token or credential auth. Uses `secretOverride` when
    /// testing an unsaved server so Keychain is never mutated prematurely.
    private let secretOverride: String?
    private let token: String?
    private let reauthGate = ReauthGate()
    private let demoMutations = DemoMutations()
    private let hostCPUCache = HostCPUCache()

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
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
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

    private func makeRequest(
        _ endpoint: Endpoint,
        body: Data? = nil,
        timeout: TimeInterval? = nil,
        accept: String = "application/json"
    ) throws -> URLRequest {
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
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let timeout { req.timeoutInterval = timeout }
        req.setValue(accept, forHTTPHeaderField: "Accept")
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
    private func send(_ endpoint: Endpoint, body: Data? = nil, timeout: TimeInterval? = nil, allowReauth: Bool = true) async throws -> Data {
        let request = try makeRequest(endpoint, body: body, timeout: timeout)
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
                    return try await send(endpoint, body: body, timeout: timeout, allowReauth: false)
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
        } catch is CancellationError {
            throw APIError.interrupted("Cancelled")
        } catch let urlError as URLError where urlError.isBackgroundInterruption {
            throw APIError.interrupted(urlError.localizedDescription)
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
        case .none, .clientCertificate:
            // Not offered for Dockhand (see BackendKind.supportedAuthMethods);
            // mTLS and no-auth are Docker Engine concerns handled at transport level.
            break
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
        let data = try await send(.systemPrune(environmentID), timeout: 300)
        return Self.parsePruneSummary(from: data)
    }

    // MARK: Containers

    func containers() async throws -> [DockerContainer] {
        if isDemo {
            var list = SampleData.containers(for: environmentID)
            for i in list.indices {
                if await demoMutations.isContainerUpdated(list[i].id) {
                    list[i].updateAvailable = false
                }
            }
            return list
        }
        var list = try decode([DockerContainer].self, from: await send(.containers(environmentID)))
        // Dockhand records image-update status in a separate endpoint rather
        // than on each container object, so merge it onto the list here.
        if let pending = try? await pendingUpdates() {
            for i in list.indices {
                let nameHit = list[i].names.contains { pending.names.contains(Self.stripSlash($0)) }
                if pending.ids.contains(list[i].id) || nameHit {
                    list[i].updateAvailable = true
                }
            }
        }
        return list
    }

    private struct PendingUpdates { let ids: Set<String>; let names: Set<String> }

    private func pendingUpdates() async throws -> PendingUpdates {
        struct Resp: Decodable {
            struct Entry: Decodable {
                let containerId: String?
                let containerName: String?
                let hasImageUpdate: Bool?
            }
            let pendingUpdates: [Entry]?
        }
        let resp = try decode(Resp.self, from: await send(.pendingUpdates(environmentID)))
        let flagged = (resp.pendingUpdates ?? []).filter { $0.hasImageUpdate == true }
        return PendingUpdates(
            ids: Set(flagged.compactMap { $0.containerId }),
            names: Set(flagged.compactMap { $0.containerName.map(Self.stripSlash) })
        )
    }

    private static func stripSlash(_ s: String) -> String {
        s.hasPrefix("/") ? String(s.dropFirst()) : s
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
        if isDemo {
            var remaining: [DockerImage] = []
            for img in SampleData.images {
                if !(await demoMutations.isImagePruned(img.id)) {
                    remaining.append(img)
                }
            }
            return remaining
        }
        return try decode([DockerImage].self, from: await send(.images(environmentID)))
    }

    func pullImage(_ reference: String) async throws {
        if isDemo {
            try? await Task.sleep(for: .milliseconds(600))
            return
        }
        let payload = try JSONSerialization.data(withJSONObject: ["image": reference.trimmingCharacters(in: .whitespaces)])
        try await send(.pullImage(environmentID), body: payload, timeout: 300)
    }

    func removeImage(id: String) async throws {
        if isDemo {
            await demoMutations.markImagesPruned([id])
            return
        }
        try await send(.removeImage(environmentID, id))
    }

    func pruneImages(all: Bool) async throws -> PruneSummary {
        if isDemo {
            let inUse = Set(SampleData.containers(for: environmentID).map(\.image))
            var removed: [String] = []
            var reclaimed = 0.0
            for img in SampleData.images {
                let alreadyPruned = await demoMutations.isImagePruned(img.id)
                if alreadyPruned { continue }
                let shouldRemove = all ? (img.isDangling || !inUse.contains(img.displayTag)) : img.isDangling
                if shouldRemove {
                    removed.append(img.id)
                    reclaimed += img.sizeBytes
                }
            }
            await demoMutations.markImagesPruned(removed)
            return PruneSummary(reclaimedBytes: reclaimed, removedCount: removed.count)
        }
        let data = try await send(.pruneImages(environmentID, all: all), timeout: 300)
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

    // MARK: Metrics

    var supportsDashboardStatsStream: Bool { true }

    /// Streams per-environment stats from Dockhand's SSE endpoint
    /// `GET /api/dashboard/stats/stream` (always sending `Accept: text/event-stream`
    /// so the server streams progressively rather than collecting all hosts first).
    func dashboardStatsStream() -> AsyncThrowingStream<DashboardEnvironmentStats, Error>? {
        AsyncThrowingStream { continuation in
            let readerTask = Task {
                let timeoutTask = Task {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { return }
                    continuation.finish(throwing: APIError.transport("Dashboard stats stream timed out."))
                }
                defer { timeoutTask.cancel() }

                do {
                    if self.isDemo {
                        let all = SampleData.allDashboardStats()
                        let ordered = all.sorted { a, b in
                            if a.id == self.environmentID { return true }
                            if b.id == self.environmentID { return false }
                            return a.id < b.id
                        }
                        for (idx, entry) in ordered.enumerated() {
                            try await Task.sleep(for: .milliseconds(idx == 0 ? 150 : 120))
                            guard !Task.isCancelled else {
                                continuation.finish()
                                return
                            }
                            continuation.yield(entry)
                        }
                        continuation.finish()
                        return
                    }

                    let bytes = try await self.openDashboardStatsStream()
                    var lineBuffer: [UInt8] = []
                    var currentEvent: String?
                    var dataLines: [String] = []
                    var shouldStop = false

                    func dispatchFrame() -> Bool {
                        let eventName = (currentEvent ?? "").lowercased()
                        let payload = dataLines.joined(separator: "\n")
                        currentEvent = nil
                        dataLines.removeAll(keepingCapacity: true)

                        if eventName == "done" {
                            continuation.finish()
                            return true
                        }
                        if eventName == "error" {
                            let message = Self.extractStreamErrorMessage(from: payload)
                            continuation.finish(throwing: APIError.transport(message))
                            return true
                        }
                        guard !payload.isEmpty,
                              let data = payload.data(using: .utf8) else {
                            return false
                        }
                        let entries = self.decodeStreamEnvironments(from: data)
                        for entry in entries {
                            continuation.yield(entry)
                        }
                        return false
                    }

                    func processLine(_ rawLine: String) -> Bool {
                        if rawLine.isEmpty {
                            return dispatchFrame()
                        }
                        if rawLine.hasPrefix(":") {
                            return false
                        }
                        if rawLine.hasPrefix("event:") {
                            currentEvent = String(rawLine.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                            return false
                        }
                        if rawLine.hasPrefix("data:") {
                            var value = String(rawLine.dropFirst(5))
                            if value.hasPrefix(" ") {
                                value.removeFirst()
                            }
                            dataLines.append(value)
                            return false
                        }
                        return false
                    }

                    // Read raw bytes (not bytes.lines) because AsyncLineSequence skips
                    // empty lines, which SSE uses as frame delimiters.
                    for try await byte in bytes {
                        if Task.isCancelled { break }
                        if byte == 0x0A { // '\n'
                            if lineBuffer.last == 0x0D { // strip '\r'
                                lineBuffer.removeLast()
                            }
                            let line = String(decoding: lineBuffer, as: UTF8.self)
                            lineBuffer.removeAll(keepingCapacity: true)
                            if processLine(line) {
                                shouldStop = true
                                break
                            }
                        } else {
                            lineBuffer.append(byte)
                        }
                    }

                    if !shouldStop && !Task.isCancelled {
                        if !lineBuffer.isEmpty {
                            if lineBuffer.last == 0x0D { lineBuffer.removeLast() }
                            let trailing = String(decoding: lineBuffer, as: UTF8.self)
                            lineBuffer.removeAll(keepingCapacity: true)
                            shouldStop = processLine(trailing)
                        }
                        if !shouldStop && (!dataLines.isEmpty || currentEvent != nil) {
                            shouldStop = dispatchFrame()
                        }
                    }

                    if !shouldStop {
                        continuation.finish()
                    }
                } catch is CancellationError {
                    continuation.finish()
                } catch let urlError as URLError where urlError.code == .cancelled {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                readerTask.cancel()
            }
        }
    }

    private func openDashboardStatsStream(allowReauth: Bool = true) async throws -> URLSession.AsyncBytes {
        var request = try makeRequest(.dashboardStatsStream(), timeout: 25, accept: "text/event-stream")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.transport("No HTTP response.")
            }
            switch http.statusCode {
            case 200..<300:
                return bytes
            case 401:
                if allowReauth && server.authMethod == .credentials {
                    try await reauthGate.run { [self] in
                        try await self.loginWithCredentials()
                    }
                    return try await openDashboardStatsStream(allowReauth: false)
                }
                throw APIError.notAuthenticated
            case 403:
                throw APIError.notAuthenticated
            case 429:
                throw APIError.rateLimited
            default:
                throw APIError.http(http.statusCode, nil)
            }
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw APIError.interrupted("Cancelled")
        } catch let urlError as URLError where urlError.isBackgroundInterruption {
            throw APIError.interrupted(urlError.localizedDescription)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private func decodeStreamEnvironments(from data: Data) -> [DashboardEnvironmentStats] {
        if let single = try? decode(DashboardEnvironmentStats.self, from: data), !single.id.isEmpty {
            return [single]
        }
        if let list = try? decode([DashboardEnvironmentStats].self, from: data) {
            let valid = list.filter { !$0.id.isEmpty }
            if !valid.isEmpty { return valid }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        for key in ["environment", "stats", "data"] {
            if let nested = obj[key] as? [String: Any],
               let nestedData = try? JSONSerialization.data(withJSONObject: nested),
               let entry = try? decode(DashboardEnvironmentStats.self, from: nestedData),
               !entry.id.isEmpty {
                return [entry]
            }
        }
        for key in ["environments", "items", "results", "data"] {
            if let nestedArray = obj[key] as? [[String: Any]],
               let nestedData = try? JSONSerialization.data(withJSONObject: nestedArray),
               let list = try? decode([DashboardEnvironmentStats].self, from: nestedData) {
                let valid = list.filter { !$0.id.isEmpty }
                if !valid.isEmpty { return valid }
            }
        }
        return []
    }

    private static func extractStreamErrorMessage(from payload: String) -> String {
        if let data = payload.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = obj["error"] as? String, !msg.isEmpty { return msg }
            if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        }
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Dashboard stats stream failed." : trimmed
    }

    func hostCPUCount() async throws -> Int? {
        if isDemo { return SampleData.systemInfo(for: environmentID).cpuCount }
        let envID = environmentID
        if let cached = await hostCPUCache.value(for: envID) {
            return cached
        }
        let data = try await send(.hostInfo(envID))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for key in ["cpus", "cpuCount", "NCPU"] {
            if let value = obj[key] as? Int, value > 0 {
                await hostCPUCache.set(value, for: envID)
                return value
            }
            if let value = obj[key] as? Double, value > 0 {
                let count = Int(value)
                await hostCPUCache.set(count, for: envID)
                return count
            }
        }
        return nil
    }

    func allDashboardStats() async throws -> [DashboardEnvironmentStats] {
        if isDemo { return SampleData.allDashboardStats() }
        return try decode([DashboardEnvironmentStats].self, from: await send(.dashboardStats()))
    }

    func dashboardStats() async throws -> DashboardEnvironmentStats? {
        if isDemo { return SampleData.dashboardStats(for: environmentID) }
        let entries = try decode([DashboardEnvironmentStats].self, from: await send(.dashboardStats()))
        return entries.first(where: { $0.id == environmentID }) ?? (environmentID.isEmpty ? entries.first : nil)
    }

    func containerStatsAll() async throws -> [ContainerStats] {
        if isDemo { return SampleData.containerStatsAll(for: environmentID) }
        return try decode([ContainerStats].self, from: await send(.containerStatsAll(environmentID)))
    }

    func hostUsage(running: [String]) async throws -> HostUsage {
        if isDemo { return SampleData.hostUsage(for: environmentID) }
        async let dashTask = dashboardStats()
        async let allStatsTask = containerStatsAll()
        let allStats = (try? await allStatsTask) ?? []
        var perCPU: [String: Double] = [:]
        var perStats: [String: ContainerStats] = [:]
        for stat in allStats where !stat.containerID.isEmpty {
            perCPU[stat.containerID] = stat.cpuPercent
            perStats[stat.containerID] = stat
        }
        if let dash = try? await dashTask {
            return HostUsage(
                cpuPercent: dash.metrics.cpuPercent,
                memPercent: dash.metrics.memoryPercent,
                memUsedBytes: dash.metrics.memoryUsed,
                memTotalBytes: dash.metrics.memoryTotal,
                perContainerCPU: perCPU,
                perContainerStats: perStats
            )
        }
        let memUsed = allStats.reduce(0.0) { $0 + $1.memUsageBytes }
        let memTotal = allStats.reduce(0.0) { max($0, $1.memLimitBytes) }
        let cpu = min(100.0, allStats.reduce(0.0) { $0 + $1.cpuPercent })
        return HostUsage(
            cpuPercent: cpu,
            memPercent: nil,
            memUsedBytes: memUsed,
            memTotalBytes: memTotal,
            perContainerCPU: perCPU,
            perContainerStats: perStats
        )
    }

    // MARK: Updates

    func pendingUpdateTargets() async throws -> (ids: Set<String>, names: Set<String>)? {
        if isDemo {
            var ids: Set<String> = []
            var names: Set<String> = []
            for container in SampleData.containers(for: environmentID) where container.updateAvailable {
                if !(await demoMutations.isContainerUpdated(container.id)) {
                    ids.insert(container.id)
                    names.insert(Self.stripSlash(container.displayName))
                }
            }
            return (ids: ids, names: names)
        }
        let pending = try await pendingUpdates()
        return (ids: pending.ids, names: pending.names)
    }

    func checkForUpdates() async throws {
        if isDemo { return }
        try await send(.checkUpdates(environmentID), timeout: 300)
    }

    func updateContainer(id: String) async throws {
        if isDemo {
            try? await Task.sleep(for: .milliseconds(900))
            await demoMutations.markContainerUpdated(id)
            return
        }
        // repullImage ensures the newer image is actually pulled before the
        // container is recreated (otherwise it just recreates the same image).
        let body = try JSONSerialization.data(withJSONObject: ["repullImage": true, "startAfterUpdate": true])
        try await send(.updateContainer(environmentID, id), body: body, timeout: 300)
    }

    func updateAllContainers() async throws {
        if isDemo {
            try? await Task.sleep(for: .milliseconds(1200))
            let ids = SampleData.containers(for: environmentID).filter(\.updateAvailable).map(\.id)
            await demoMutations.markContainersUpdated(ids)
            return
        }
        // Dockhand's batch-update recreates a specific set of containers with
        // their latest images; target the ones flagged with pending updates.
        let ids = Array(try await pendingUpdates().ids)
        guard !ids.isEmpty else { return }
        let body = try JSONSerialization.data(withJSONObject: ["containerIds": ids])
        try await send(.updateAll(environmentID), body: body, timeout: 300)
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
        // Plain JSON responses (volumes / networks / system-all): { success, result } or a bare Docker report.
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return summarizePrune(unwrapPruneResult(obj))
        }
        // Image prune streams Server-Sent Events; the final `data:` line carries { success, result }.
        if let text = String(data: data, encoding: .utf8) {
            var last: [String: Any]?
            for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("data:") else { continue }
                let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if let d = json.data(using: .utf8),
                   let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    last = o
                }
            }
            if let last { return summarizePrune(unwrapPruneResult(last)) }
        }
        return PruneSummary(reclaimedBytes: 0, removedCount: 0)
    }

    /// Dockhand wraps the Docker report as { success, result: {...} }; unwrap to the report.
    private static func unwrapPruneResult(_ obj: [String: Any]) -> [String: Any] {
        (obj["result"] as? [String: Any]) ?? obj
    }

    private static func summarizePrune(_ obj: [String: Any]) -> PruneSummary {
        let bytes = (obj["SpaceReclaimed"] ?? obj["spaceReclaimed"] ?? obj["reclaimed"]) as? Double
            ?? Double((obj["SpaceReclaimed"] ?? obj["spaceReclaimed"] ?? 0) as? Int ?? 0)
        var count = 0
        for key in ["ImagesDeleted", "VolumesDeleted", "ContainersDeleted", "NetworksDeleted", "deleted"] {
            if let arr = obj[key] as? [Any] { count += arr.count }
        }
        if count == 0, let c = obj["count"] as? Int { count = c }
        return PruneSummary(reclaimedBytes: bytes, removedCount: count)
    }
}
