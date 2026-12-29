import Foundation

/// Backend adapter for the raw Docker Engine API (v1.43+, e.g. `:2375` via a
/// socket proxy on a trusted LAN or `:2376` with mTLS client certificates).
final class DockerEngineBackend: ContainerBackend, @unchecked Sendable {
    let server: Server
    let capabilities: BackendCapabilities = .dockerEngine
    let isDemo: Bool

    private let session: URLSession
    private let clientIdentityData: Data?
    private let clientIdentityPassphrase: String

    init(
        server: Server,
        demo: Bool = false,
        secretOverride: String? = nil,
        clientIdentityDataOverride: Data? = nil
    ) {
        self.server = server
        self.isDemo = demo

        if server.authMethod == .clientCertificate {
            self.clientIdentityData = clientIdentityDataOverride ?? KeychainStore.clientIdentityData(for: server.id)
            self.clientIdentityPassphrase = secretOverride ?? KeychainStore.secret(for: server.id) ?? ""
        } else {
            self.clientIdentityData = nil
            self.clientIdentityPassphrase = ""
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = true
        self.session = NetworkSession.make(
            config,
            server: server,
            clientIdentityData: self.clientIdentityData,
            clientIdentityPassphrase: self.clientIdentityPassphrase
        )
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    var environmentID: String { "local" }

    // MARK: Request helpers

    @discardableResult
    private func send(
        path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval? = nil,
        allowNotModified: Bool = false
    ) async throws -> Data {
        guard let base = server.baseURL else { throw APIError.invalidURL }
        let url = try DockerEngineWire.buildURL(base: base, pathPrefix: "", path: path, query: query)

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let timeout { req.timeoutInterval = timeout }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.transport("No HTTP response.")
            }
            if allowNotModified && http.statusCode == 304 {
                return data
            }
            switch http.statusCode {
            case 200..<300:
                return data
            case 401, 403:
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

    func authenticate() async throws {
        if isDemo { return }
        if server.authMethod == .clientCertificate {
            guard let data = clientIdentityData, !data.isEmpty else {
                throw APIError.transport("No mTLS client certificate (.p12) configured.")
            }
            guard PinningTLSDelegate.loadClientIdentity(from: data, passphrase: clientIdentityPassphrase) != nil else {
                throw APIError.transport("Couldn't unlock the client certificate. Check the .p12 file and passphrase.")
            }
        }
        _ = try await send(path: "/version")
    }

    func logout() async throws {
        // Docker Engine API is stateless per connection.
    }

    // MARK: Environments & System

    private struct DaemonHostInfo: Decodable {
        let Name: String?
        let ContainersRunning: Int?
        let Containers: Int?
    }

    func environments() async throws -> [DockerEnvironment] {
        if isDemo { return SampleData.environments }
        let daemonInfo = (try? await send(path: "/info"))
            .flatMap { try? DockerEngineWire.decode(DaemonHostInfo.self, from: $0) }
        return [
            DockerEnvironment(
                id: environmentID,
                name: daemonInfo?.Name?.isEmpty == false ? daemonInfo!.Name! : server.name,
                status: "up",
                type: "local",
                hostname: server.displayHost,
                runningContainers: daemonInfo?.ContainersRunning,
                totalContainers: daemonInfo?.Containers
            )
        ]
    }

    func systemInfo() async throws -> SystemInfo {
        if isDemo { return SampleData.systemInfo(for: environmentID) }
        do {
            let data = try await send(path: "/info")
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
        let containersData = try? await send(path: "/containers/prune", method: "POST")
        let networksData = try? await send(path: "/networks/prune", method: "POST")
        let imagesData = try await send(path: "/images/prune", method: "POST")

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
            path: "/containers/json",
            query: [URLQueryItem(name: "all", value: "1")]
        )
        return try DockerEngineWire.decode([DockerContainer].self, from: data)
    }

    func stats(for id: String) async throws -> ContainerStats {
        if isDemo { return SampleData.randomStats(for: id) }
        let data = try await send(
            path: "/containers/\(Endpoint.seg(id))/stats",
            query: [URLQueryItem(name: "stream", value: "false")]
        )
        return try DockerEngineWire.parseStats(from: data)
    }

    func inspectContainer(id: String) async throws -> ContainerInspect? {
        if isDemo { return SampleData.inspect(for: id) }
        let data = try await send(path: "/containers/\(Endpoint.seg(id))/json")
        return ContainerInspect.parse(from: data)
    }

    func perform(_ action: ContainerAction, on id: String) async throws {
        if isDemo { return }
        let ep = DockerEngineWire.containerActionEndpoint(pathPrefix: "", id: id, action: action)
        let allow304 = action != .remove && action != .kill
        try await send(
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
            path: "/containers/create",
            method: "POST",
            query: query,
            body: body
        )
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let createdID = (obj?["Id"] ?? obj?["id"]) as? String
        if let createdID, !createdID.isEmpty {
            try await send(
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
        let data = try await send(path: "/images/json")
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
            path: "/images/create",
            method: "POST",
            query: query,
            timeout: 300
        )
        try DockerEngineWire.checkPullStreamError(in: data)
    }

    func removeImage(id: String) async throws {
        if isDemo { return }
        try await send(path: "/images/\(Endpoint.seg(id))", method: "DELETE")
    }

    func pruneImages(all: Bool) async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 96_000_000, removedCount: all ? 3 : 1) }
        var query: [URLQueryItem] = []
        if all { query.append(.init(name: "filters", value: #"{"dangling":["false"]}"#)) }
        let data = try await send(path: "/images/prune", method: "POST", query: query)
        return DockerEngineWire.parsePruneSummary(from: data)
    }

    // MARK: Volumes & Networks

    func volumes() async throws -> [DockerVolume] {
        if isDemo { return SampleData.volumes }
        let data = try await send(path: "/volumes")
        return try DockerEngineWire.parseVolumes(from: data)
    }

    func removeVolume(name: String) async throws {
        if isDemo { return }
        try await send(path: "/volumes/\(Endpoint.seg(name))", method: "DELETE")
    }

    func pruneVolumes() async throws -> PruneSummary {
        if isDemo { return PruneSummary(reclaimedBytes: 42_000_000, removedCount: 1) }
        let data = try await send(path: "/volumes/prune", method: "POST")
        return DockerEngineWire.parsePruneSummary(from: data)
    }

    func networks() async throws -> [DockerNetwork] {
        if isDemo { return SampleData.networks }
        let data = try await send(path: "/networks")
        return try DockerEngineWire.decode([DockerNetwork].self, from: data)
    }

    func removeNetwork(id: String) async throws {
        if isDemo { return }
        try await send(path: "/networks/\(Endpoint.seg(id))", method: "DELETE")
    }

    // MARK: Stacks (read-only grouping via Compose / Swarm labels)

    func stacks() async throws -> [ComposeStack] {
        if isDemo { return SampleData.stacks(for: environmentID) }
        let all = try await containers()
        var grouped: [String: [DockerContainer]] = [:]
        for container in all {
            guard let name = container.stackName, !name.isEmpty else { continue }
            grouped[name, default: []].append(container)
        }
        return grouped.map { name, members in
            let runningCount = members.filter { $0.state.isRunning }.count
            let status: String
            if runningCount == members.count {
                status = "running"
            } else if runningCount > 0 {
                status = "partial"
            } else {
                status = "exited"
            }
            return ComposeStack(
                id: name,
                name: name,
                statusRaw: status,
                serviceCount: members.count,
                composeYAML: nil
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setStack(_ name: String, running: Bool) async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support modifying Compose stacks.")
    }

    func restartStack(_ name: String) async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support modifying Compose stacks.")
    }

    func updateStack(_ name: String) async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support modifying Compose stacks.")
    }

    func stackCompose(name: String) async throws -> String {
        if isDemo { return SampleData.composeYAML(for: name) }
        return ""
    }

    func saveStackCompose(name: String, yaml: String) async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support modifying Compose stacks.")
    }

    // MARK: Updates (not supported by Docker Engine API)

    func checkForUpdates() async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support image update checks directly.")
    }

    func updateContainer(id: String) async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support single-container updates directly.")
    }

    func updateAllContainers() async throws {
        if isDemo { return }
        throw APIError.unsupported("Docker Engine API does not support bulk container updates directly.")
    }

    // MARK: Logs & Terminal

    func makeLogStream(containerID: String) -> LogStream {
        guard let base = server.baseURL,
              let logsURL = try? DockerEngineWire.buildURL(
                  base: base,
                  pathPrefix: "",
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
            pathPrefix: "",
            path: "/containers/\(Endpoint.seg(containerID))/json"
        )
        return LogStream(
            server: server,
            logsURL: logsURL,
            inspectURL: inspectURL,
            headersProvider: { [:] },
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase,
            demo: isDemo
        )
    }

    func makeExecStream(containerID: String) -> ExecStream {
        guard let base = server.baseURL,
              let execCreateURL = try? DockerEngineWire.buildURL(
                  base: base,
                  pathPrefix: "",
                  path: "/containers/\(Endpoint.seg(containerID))/exec"
              ) else {
            return ExecStream(
                server: server,
                execCreateURL: URL(string: "https://invalid.local")!,
                execStartPathPrefix: "",
                demo: isDemo
            )
        }
        return ExecStream(
            server: server,
            execCreateURL: execCreateURL,
            execStartPathPrefix: "",
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase,
            demo: isDemo
        )
    }
}
