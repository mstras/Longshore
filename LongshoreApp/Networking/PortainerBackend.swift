import Foundation

// MARK: - Portainer state coordinator

private actor PortainerState {
    var jwt: String?
    var stackIDByName: [String: Int] = [:]

    func setJWT(_ token: String?) {
        jwt = token
    }

    func getJWT() -> String? {
        jwt
    }

    func updateStacks(_ mapping: [String: Int]) {
        stackIDByName = mapping
    }

    func stackID(for name: String) -> Int? {
        if let exact = stackIDByName[name] { return exact }
        let lower = name.lowercased()
        return stackIDByName.first(where: { $0.key.lowercased() == lower })?.value
    }
}

// MARK: - Portainer Backend

/// Backend adapter for Portainer CE / BE (REST API + proxied Docker Engine API).
final class PortainerBackend: ContainerBackend, @unchecked Sendable {
    let server: Server
    let capabilities: BackendCapabilities = .portainer
    let isDemo: Bool

    private let session: URLSession
    private let secretOverride: String?
    private let apiKey: String?
    private let state = PortainerState()
    private let reauthGate = ReauthGate()

    init(server: Server, demo: Bool = false, secretOverride: String? = nil) {
        self.server = server
        self.isDemo = demo
        self.secretOverride = secretOverride
        let resolvedSecret = secretOverride ?? KeychainStore.secret(for: server.id)
        self.apiKey = server.authMethod == .apiToken ? resolvedSecret : nil

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = true
        self.session = NetworkSession.make(config, server: server)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    var environmentID: String {
        server.selectedEnvironmentID.isEmpty ? "1" : server.selectedEnvironmentID
    }

    private var dockerPrefix: String {
        "/api/endpoints/\(Endpoint.seg(environmentID))/docker"
    }

    // MARK: Request helpers

    private func authHeaders() async -> [String: String] {
        switch server.authMethod {
        case .apiToken:
            if let apiKey, !apiKey.isEmpty {
                return ["X-API-Key": apiKey]
            }
            return [:]
        case .credentials:
            if let jwt = await state.getJWT(), !jwt.isEmpty {
                return ["Authorization": "Bearer \(jwt)"]
            }
            return [:]
        case .none, .clientCertificate:
            return [:]
        }
    }

    private func ensuredAuthHeaders() async throws -> [String: String] {
        if server.authMethod == .credentials, await state.getJWT() == nil {
            try await reauthGate.run { [self] in
                try await self.loginWithCredentials()
            }
        }
        return await authHeaders()
    }

    private func makeRequest(
        pathPrefix: String = "",
        path: String,
        method: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval? = nil,
        includeAuth: Bool = true
    ) async throws -> URLRequest {
        guard let base = server.baseURL else { throw APIError.invalidURL }
        let url = try DockerEngineWire.buildURL(base: base, pathPrefix: pathPrefix, path: path, query: query)

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let timeout { req.timeoutInterval = timeout }
        if includeAuth {
            let headers = await authHeaders()
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @discardableResult
    private func send(
        pathPrefix: String = "",
        path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval? = nil,
        allowNotModified: Bool = false,
        allowReauth: Bool = true
    ) async throws -> Data {
        if server.authMethod == .credentials && path != "/api/auth" && allowReauth {
            if await state.getJWT() == nil {
                try await reauthGate.run { [self] in
                    try await self.loginWithCredentials()
                }
            }
        }

        let request = try await makeRequest(
            pathPrefix: pathPrefix,
            path: path,
            method: method,
            query: query,
            body: body,
            timeout: timeout,
            includeAuth: path != "/api/auth"
        )

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.transport("No HTTP response.")
            }
            if allowNotModified && http.statusCode == 304 {
                return data
            }
            switch http.statusCode {
            case 200..<300:
                return data
            case 401:
                if allowReauth && server.authMethod == .credentials && path != "/api/auth" {
                    try await reauthGate.run { [self] in
                        try await self.loginWithCredentials()
                    }
                    return try await send(
                        pathPrefix: pathPrefix,
                        path: path,
                        method: method,
                        query: query,
                        body: body,
                        timeout: timeout,
                        allowNotModified: allowNotModified,
                        allowReauth: false
                    )
                }
                throw APIError.notAuthenticated
            case 403:
                throw APIError.notAuthenticated
            case 429:
                throw APIError.rateLimited
            default:
                let msg = DockerEngineWire.extractErrorMessage(from: data)
                throw APIError.http(http.statusCode, msg)
            }
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    // MARK: Auth

    private func loginWithCredentials() async throws {
        let password = secretOverride ?? KeychainStore.secret(for: server.id) ?? ""
        let payload = try JSONSerialization.data(withJSONObject: [
            "username": server.username,
            "password": password
        ])
        let data = try await send(
            path: "/api/auth",
            method: "POST",
            body: payload,
            allowReauth: false
        )
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let jwt = obj["jwt"] as? String, !jwt.isEmpty else {
            throw APIError.notAuthenticated
        }
        await state.setJWT(jwt)
    }

    func authenticate() async throws {
        if isDemo { return }
        switch server.authMethod {
        case .apiToken:
            _ = try await send(path: "/api/endpoints", allowReauth: false)
        case .credentials:
            try await loginWithCredentials()
        case .none, .clientCertificate:
            throw APIError.unsupported("Portainer requires an API token or username/password.")
        }
    }

    func logout() async throws {
        if isDemo { return }
        if server.authMethod == .credentials, await state.getJWT() != nil {
            _ = try? await send(path: "/api/auth/logout", method: "POST", allowReauth: false)
        }
        await state.setJWT(nil)
    }

    // MARK: Environments & System

    private struct PortainerEndpointDTO: Decodable {
        struct Snapshot: Decodable {
            let RunningContainerCount: Int?
            let ContainerCount: Int?
            let StoppedContainerCount: Int?
        }

        let Id: Int
        let Name: String
        let `Type`: Int?
        let URL: String?
        let Status: Int?
        let Snapshots: [Snapshot]?
    }

    func environments() async throws -> [DockerEnvironment] {
        if isDemo { return SampleData.environments }
        let data = try await send(path: "/api/endpoints")
        let dtos = try DockerEngineWire.decode([PortainerEndpointDTO].self, from: data)
        let dockerTypes: Set<Int> = [1, 2, 4]
        let filtered = dtos.filter { dto in
            guard let t = dto.`Type` else { return true }
            return dockerTypes.contains(t)
        }
        let source = filtered.isEmpty ? dtos : filtered
        return source.map { dto in
            let snap = dto.Snapshots?.first
            let total = snap?.ContainerCount ?? snap.flatMap { s in
                if let r = s.RunningContainerCount, let st = s.StoppedContainerCount { return r + st }
                return nil
            }
            let typeLabel: String
            switch dto.`Type` {
            case 1: typeLabel = "local"
            case 2, 4: typeLabel = "remote"
            default: typeLabel = "remote"
            }
            return DockerEnvironment(
                id: String(dto.Id),
                name: dto.Name,
                status: dto.Status == 1 ? "up" : "down",
                type: typeLabel,
                hostname: dto.URL,
                runningContainers: snap?.RunningContainerCount,
                totalContainers: total
            )
        }
    }

    func systemInfo() async throws -> SystemInfo {
        if isDemo { return SampleData.systemInfo(for: environmentID) }
        do {
            let data = try await send(pathPrefix: dockerPrefix, path: "/info")
            return try DockerEngineWire.decode(SystemInfo.self, from: data)
        } catch {
            return SystemInfo(
                containersRunning: 0,
                containersStopped: 0,
                imagesCount: 0,
                cpuCount: 0,
                memTotalBytes: 0,
                dockerVersion: nil,
                osName: nil
            )
        }
    }

    func systemPrune() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 318_000_000, removedCount: 4) }
        let containersData = try? await send(pathPrefix: dockerPrefix, path: "/containers/prune", method: "POST")
        let networksData = try? await send(pathPrefix: dockerPrefix, path: "/networks/prune", method: "POST")
        let imagesData = try await send(pathPrefix: dockerPrefix, path: "/images/prune", method: "POST")

        let summaries = [
            containersData.map(DockerEngineWire.parsePruneSummary),
            networksData.map(DockerEngineWire.parsePruneSummary),
            DockerEngineWire.parsePruneSummary(from: imagesData)
        ].compactMap { $0 }

        return PruneSummary(
            reclaimedBytes: summaries.reduce(0) { $0 + $1.reclaimedBytes },
            removedCount: summaries.reduce(0) { $0 + $1.removedCount }
        )
    }

    // MARK: Containers

    func containers() async throws -> [DockerContainer] {
        if isDemo { return SampleData.containers(for: environmentID) }
        let data = try await send(
            pathPrefix: dockerPrefix,
            path: "/containers/json",
            query: [URLQueryItem(name: "all", value: "1")]
        )
        return try DockerEngineWire.decode([DockerContainer].self, from: data)
    }

    func stats(for id: String) async throws -> ContainerStats {
        if isDemo { return SampleData.randomStats(for: id) }
        let data = try await send(
            pathPrefix: dockerPrefix,
            path: "/containers/\(Endpoint.seg(id))/stats",
            query: [URLQueryItem(name: "stream", value: "false")]
        )
        return try DockerEngineWire.parseStats(from: data)
    }

    func inspectContainer(id: String) async throws -> ContainerInspect? {
        if isDemo { return SampleData.inspect(for: id) }
        let data = try await send(
            pathPrefix: dockerPrefix,
            path: "/containers/\(Endpoint.seg(id))/json"
        )
        return ContainerInspect.parse(from: data)
    }

    func perform(_ action: ContainerAction, on id: String) async throws {
        if isDemo { return }
        let ep = DockerEngineWire.containerActionEndpoint(pathPrefix: dockerPrefix, id: id, action: action)
        let allow304 = action != .remove && action != .kill
        try await send(
            pathPrefix: ep.pathPrefix,
            path: ep.path,
            method: ep.method,
            query: ep.query,
            allowNotModified: allow304
        )
    }

    @discardableResult
    func createContainer(_ spec: ContainerSpec) async throws -> String? {
        if isDemo { return "demo-\(UUID().uuidString.prefix(12))" }
        let trimmedName = spec.name.trimmingCharacters(in: .whitespaces)
        var query: [URLQueryItem] = []
        if !trimmedName.isEmpty {
            query.append(URLQueryItem(name: "name", value: trimmedName))
        }
        let body = try DockerEngineWire.createContainerBody(for: spec)
        let data = try await send(
            pathPrefix: dockerPrefix,
            path: "/containers/create",
            method: "POST",
            query: query,
            body: body
        )
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let createdID = (obj?["Id"] ?? obj?["id"]) as? String
        if let createdID, !createdID.isEmpty {
            try await send(
                pathPrefix: dockerPrefix,
                path: "/containers/\(Endpoint.seg(createdID))/start",
                method: "POST",
                allowNotModified: true
            )
        }
        return createdID
    }

    // MARK: Images

    func images() async throws -> [DockerImage] {
        if isDemo { return SampleData.images }
        let data = try await send(pathPrefix: dockerPrefix, path: "/images/json")
        return try DockerEngineWire.decode([DockerImage].self, from: data)
    }

    func pullImage(_ reference: String) async throws {
        if isDemo {
            try? await Task.sleep(for: .milliseconds(600))
            return
        }
        let (fromImage, tag) = DockerEngineWire.splitImageReference(reference)
        var query = [URLQueryItem(name: "fromImage", value: fromImage)]
        if let tag {
            query.append(URLQueryItem(name: "tag", value: tag))
        }
        let data = try await send(
            pathPrefix: dockerPrefix,
            path: "/images/create",
            method: "POST",
            query: query,
            timeout: 300
        )
        try DockerEngineWire.checkPullStreamError(in: data)
    }

    func removeImage(id: String) async throws {
        if isDemo { return }
        try await send(
            pathPrefix: dockerPrefix,
            path: "/images/\(Endpoint.seg(id))",
            method: "DELETE"
        )
    }

    func pruneImages(all: Bool) async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 96_000_000, removedCount: all ? 3 : 1) }
        var query: [URLQueryItem] = []
        if all { query.append(.init(name: "filters", value: #"{"dangling":["false"]}"#)) }
        let data = try await send(pathPrefix: dockerPrefix, path: "/images/prune", method: "POST", query: query)
        return DockerEngineWire.parsePruneSummary(from: data)
    }

    // MARK: Volumes & Networks

    func volumes() async throws -> [DockerVolume] {
        if isDemo { return SampleData.volumes }
        let data = try await send(pathPrefix: dockerPrefix, path: "/volumes")
        return try DockerEngineWire.parseVolumes(from: data)
    }

    func removeVolume(name: String) async throws {
        if isDemo { return }
        try await send(
            pathPrefix: dockerPrefix,
            path: "/volumes/\(Endpoint.seg(name))",
            method: "DELETE"
        )
    }

    func pruneVolumes() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 42_000_000, removedCount: 1) }
        let data = try await send(pathPrefix: dockerPrefix, path: "/volumes/prune", method: "POST")
        return DockerEngineWire.parsePruneSummary(from: data)
    }

    func networks() async throws -> [DockerNetwork] {
        if isDemo { return SampleData.networks }
        let data = try await send(pathPrefix: dockerPrefix, path: "/networks")
        return try DockerEngineWire.decode([DockerNetwork].self, from: data)
    }

    func removeNetwork(id: String) async throws {
        if isDemo { return }
        try await send(
            pathPrefix: dockerPrefix,
            path: "/networks/\(Endpoint.seg(id))",
            method: "DELETE"
        )
    }

    // MARK: Stacks (native Portainer API)

    private struct PortainerStackDTO: Decodable {
        let Id: Int
        let Name: String
        let EndpointId: Int?
        let Status: Int?
    }

    func stacks() async throws -> [ComposeStack] {
        if isDemo { return SampleData.stacks(for: environmentID) }

        var query: [URLQueryItem] = []
        let targetEndpointID = Int(environmentID)
        if let targetEndpointID,
           let filterData = try? JSONSerialization.data(withJSONObject: ["EndpointID": targetEndpointID]),
           let filterString = String(data: filterData, encoding: .utf8) {
            query.append(URLQueryItem(name: "filters", value: filterString))
        }

        async let containersTask = try? self.containers()
        let data = try await send(path: "/api/stacks", query: query)
        let dtos = try DockerEngineWire.decode([PortainerStackDTO].self, from: data)
        let allContainers = await containersTask ?? []

        let filtered = dtos.filter { dto in
            guard let targetEndpointID, let eid = dto.EndpointId else { return true }
            return eid == targetEndpointID
        }

        var idMap: [String: Int] = [:]
        var result: [ComposeStack] = []
        for dto in filtered {
            idMap[dto.Name] = dto.Id
            let count = allContainers.filter {
                $0.stackName?.caseInsensitiveCompare(dto.Name) == .orderedSame
            }.count
            result.append(
                ComposeStack(
                    id: String(dto.Id),
                    name: dto.Name,
                    statusRaw: dto.Status == 1 ? "running" : "exited",
                    serviceCount: count > 0 ? count : nil,
                    composeYAML: nil
                )
            )
        }
        await state.updateStacks(idMap)
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func resolveStackID(for name: String) async throws -> Int {
        if let cached = await state.stackID(for: name) {
            return cached
        }
        _ = try await stacks()
        if let refreshed = await state.stackID(for: name) {
            return refreshed
        }
        throw APIError.http(404, "Stack \"\(name)\" not found.")
    }

    private func fetchStackEnv(stackID: Int) async -> [[String: Any]] {
        guard let data = try? await send(path: "/api/stacks/\(stackID)"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let env = obj["Env"] as? [[String: Any]] else {
            return []
        }
        return env
    }

    func setStack(_ name: String, running: Bool) async throws {
        if isDemo { return }
        let sid = try await resolveStackID(for: name)
        let verb = running ? "start" : "stop"
        try await send(
            path: "/api/stacks/\(sid)/\(verb)",
            method: "POST",
            query: [URLQueryItem(name: "endpointId", value: environmentID)]
        )
    }

    func restartStack(_ name: String) async throws {
        if isDemo { return }
        try await setStack(name, running: false)
        try await setStack(name, running: true)
    }

    func updateStack(_ name: String) async throws {
        if isDemo { return }
        let sid = try await resolveStackID(for: name)
        let yaml = try await stackCompose(name: name)
        let env = await fetchStackEnv(stackID: sid)
        let payload = try JSONSerialization.data(withJSONObject: [
            "stackFileContent": yaml,
            "env": env,
            "prune": false,
            "pullImage": true
        ])
        try await send(
            path: "/api/stacks/\(sid)",
            method: "PUT",
            query: [URLQueryItem(name: "endpointId", value: environmentID)],
            body: payload,
            timeout: 300
        )
    }

    func stackCompose(name: String) async throws -> String {
        if isDemo { return SampleData.composeYAML(for: name) }
        let sid = try await resolveStackID(for: name)
        let data = try await send(path: "/api/stacks/\(sid)/file")
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let content = obj["StackFileContent"] as? String {
            return content
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func saveStackCompose(name: String, yaml: String) async throws {
        if isDemo { return }
        let sid = try await resolveStackID(for: name)
        let env = await fetchStackEnv(stackID: sid)
        let payload = try JSONSerialization.data(withJSONObject: [
            "stackFileContent": yaml,
            "env": env,
            "prune": false,
            "pullImage": false
        ])
        try await send(
            path: "/api/stacks/\(sid)",
            method: "PUT",
            query: [URLQueryItem(name: "endpointId", value: environmentID)],
            body: payload
        )
    }

    // MARK: Updates (not natively supported by Portainer API)

    func checkForUpdates() async throws {
        if isDemo { return }
        throw APIError.unsupported("Portainer does not support image update checks directly.")
    }

    func updateContainer(id: String) async throws {
        if isDemo { return }
        throw APIError.unsupported("Portainer does not support single-container updates directly.")
    }

    func updateAllContainers() async throws {
        if isDemo { return }
        throw APIError.unsupported("Portainer does not support bulk container updates directly.")
    }

    // MARK: Logs & Terminal

    func makeLogStream(containerID: String) -> LogStream {
        guard let base = server.baseURL,
              let logsURL = try? DockerEngineWire.buildURL(
                  base: base,
                  pathPrefix: dockerPrefix,
                  path: "/containers/\(Endpoint.seg(containerID))/logs",
                  query: [
                      URLQueryItem(name: "stdout", value: "1"),
                      URLQueryItem(name: "stderr", value: "1"),
                      URLQueryItem(name: "follow", value: "1"),
                      URLQueryItem(name: "tail", value: "200")
                  ]
              ) else {
            return LogStream(
                server: server,
                logsURL: URL(string: "https://invalid.local")!,
                demo: isDemo
            )
        }
        let inspectURL = try? DockerEngineWire.buildURL(
            base: base,
            pathPrefix: dockerPrefix,
            path: "/containers/\(Endpoint.seg(containerID))/json"
        )
        return LogStream(
            server: server,
            logsURL: logsURL,
            inspectURL: inspectURL,
            headersProvider: { [weak self] in
                guard let self else { return [:] }
                return try await self.ensuredAuthHeaders()
            },
            demo: isDemo
        )
    }

    func makeExecStream(containerID: String) -> ExecStream {
        guard let base = server.baseURL,
              let execCreateURL = try? DockerEngineWire.buildURL(
                  base: base,
                  pathPrefix: dockerPrefix,
                  path: "/containers/\(Endpoint.seg(containerID))/exec"
              ),
              let wsBaseURL = try? DockerEngineWire.buildURL(
                  base: base,
                  path: "/api/websocket/exec"
              ) else {
            return ExecStream(
                server: server,
                execCreateURL: URL(string: "https://invalid.local")!,
                wsBaseURL: URL(string: "wss://invalid.local")!,
                endpointID: environmentID,
                headersProvider: { [:] },
                wsTokenProvider: { nil },
                demo: isDemo
            )
        }
        return ExecStream(
            server: server,
            execCreateURL: execCreateURL,
            wsBaseURL: wsBaseURL,
            endpointID: environmentID,
            headersProvider: { [weak self] in
                guard let self else { return [:] }
                return try await self.ensuredAuthHeaders()
            },
            wsTokenProvider: { [weak self] in
                guard let self, self.server.authMethod == .credentials else { return nil }
                _ = try await self.ensuredAuthHeaders()
                return await self.state.getJWT()
            },
            demo: isDemo
        )
    }
}
