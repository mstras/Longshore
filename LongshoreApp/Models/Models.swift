import SwiftUI

// MARK: - Server (a configured Docker management backend)

enum BackendKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case dockhand
    case portainer
    case dockerEngine

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dockhand:     return "Dockhand"
        case .portainer:    return "Portainer"
        case .dockerEngine: return "Docker Engine"
        }
    }

    var shortLabel: String {
        switch self {
        case .dockhand:     return "Dockhand"
        case .portainer:    return "Portainer"
        case .dockerEngine: return "Docker"
        }
    }

    var defaultURLPlaceholder: String {
        switch self {
        case .dockhand:     return "https://host:3000"
        case .portainer:    return "https://host:9443"
        case .dockerEngine: return "http://host:2375"
        }
    }

    var supportedAuthMethods: [AuthMethod] {
        switch self {
        case .dockhand:     return [.apiToken, .credentials]
        case .portainer:    return [.apiToken, .credentials]
        case .dockerEngine: return [.none, .clientCertificate]
        }
    }

    var defaultAuthMethod: AuthMethod {
        switch self {
        case .dockhand, .portainer: return .apiToken
        case .dockerEngine:         return .none
        }
    }

    /// SF Symbol used to mark the backend in lists and switchers.
    var symbol: String {
        switch self {
        case .dockhand:     return "shippingbox.fill"
        case .portainer:    return "cube.transparent.fill"
        case .dockerEngine: return "cube.fill"
        }
    }

    /// Accent tint for the backend badge — orange for the native app,
    /// distinct muted hues for the two external backends.
    var tint: Color {
        switch self {
        case .dockhand:     return Color(light: 0xB4701B, dark: 0xEAA53C)
        case .portainer:    return Color(light: 0x1C7FB8, dark: 0x4FB8E8)
        case .dockerEngine: return Color(light: 0x475569, dark: 0x94A3B8)
        }
    }
}

enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case apiToken
    case credentials
    case none
    case clientCertificate
    var id: String { rawValue }
    var label: String {
        switch self {
        case .apiToken:          return "API Token"
        case .credentials:       return "Username & Password"
        case .none:              return "None"
        case .clientCertificate: return "Client TLS Cert (mTLS)"
        }
    }
}

/// Non-secret metadata about a configured server.
/// The actual token / password / mTLS client identity is stored separately in the Keychain.
struct Server: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var backendKind: BackendKind = .dockhand
    var authMethod: AuthMethod = .apiToken
    var username: String = ""
    /// Allow self-signed / internal TLS certs (common on homelab setups).
    /// Prefer `pinnedCertificatePEM` over this; this is a last-resort blanket bypass.
    var allowInsecureTLS: Bool = false
    /// Optional PEM certificate (leaf or CA) to pin. When set, TLS is validated
    /// strictly against this cert only — a safe way to trust a self-signed server.
    var pinnedCertificatePEM: String = ""
    /// Selected environment / endpoint id (multi-host). Empty = default/local.
    var selectedEnvironmentID: String = ""

    enum CodingKeys: String, CodingKey {
        case id, name, urlString, backendKind, authMethod, username
        case allowInsecureTLS, pinnedCertificatePEM, selectedEnvironmentID
    }

    init(
        id: UUID = UUID(),
        name: String,
        urlString: String,
        backendKind: BackendKind = .dockhand,
        authMethod: AuthMethod = .apiToken,
        username: String = "",
        allowInsecureTLS: Bool = false,
        pinnedCertificatePEM: String = "",
        selectedEnvironmentID: String = ""
    ) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.backendKind = backendKind
        self.authMethod = authMethod
        self.username = username
        self.allowInsecureTLS = allowInsecureTLS
        self.pinnedCertificatePEM = pinnedCertificatePEM
        self.selectedEnvironmentID = selectedEnvironmentID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.urlString = try c.decode(String.self, forKey: .urlString)
        self.backendKind = try c.decodeIfPresent(BackendKind.self, forKey: .backendKind) ?? .dockhand
        self.authMethod = try c.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .apiToken
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.allowInsecureTLS = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureTLS) ?? false
        self.pinnedCertificatePEM = try c.decodeIfPresent(String.self, forKey: .pinnedCertificatePEM) ?? ""
        self.selectedEnvironmentID = try c.decodeIfPresent(String.self, forKey: .selectedEnvironmentID) ?? ""
    }

    /// Trims whitespace and trailing slashes, ensuring a valid http/https URL.
    static func normalizedURLString(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") && s.count > 8 { s.removeLast() }
        return s
    }

    var baseURL: URL? {
        let normalized = Self.normalizedURLString(urlString)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    var displayHost: String {
        guard let host = baseURL?.host else { return urlString }
        if let port = baseURL?.port { return "\(host):\(port)" }
        return host
    }
}

// MARK: - Environment (a Docker host managed by Dockhand)

/// A Docker host managed by Dockhand. With Hawser, one Dockhand instance can
/// manage several hosts; each shows up here as an "environment" selected via the
/// `?env=<id>` query param. Decoding is tolerant because Dockhand returns the id
/// as either a number or a string and uses several key spellings across versions.
struct DockerEnvironment: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var status: String?
    var type: String?            // local / hawser / remote / tcp ...
    var hostname: String?
    var runningContainers: Int?
    var totalContainers: Int?

    init(id: String, name: String, status: String? = nil, type: String? = nil,
         hostname: String? = nil, runningContainers: Int? = nil, totalContainers: Int? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.type = type
        self.hostname = hostname
        self.runningContainers = runningContainers
        self.totalContainers = totalContainers
    }

    var isOnline: Bool {
        let s = (status ?? "").lowercased()
        return ["up", "online", "active", "connected", "running", "healthy"].contains { s.contains($0) }
    }

    var isLocal: Bool { (type ?? "").lowercased().contains("local") }

    var typeLabel: String {
        let t = (type ?? "").lowercased()
        if t.contains("local") { return "Local" }
        if t.contains("hawser") { return "Hawser" }
        if t.contains("remote") || t.contains("tcp") { return "Remote" }
        return type?.capitalized ?? "Environment"
    }

    private struct Key: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func str(_ keys: [String]) -> String? {
            for k in keys {
                if let v = try? c.decode(String.self, forKey: Key(k)) { return v }
                if let i = try? c.decode(Int.self, forKey: Key(k)) { return String(i) }
            }
            return nil
        }
        func int(_ keys: [String]) -> Int? {
            for k in keys { if let v = try? c.decode(Int.self, forKey: Key(k)) { return v } }
            return nil
        }
        self.id = str(["id", "environmentId", "envId", "ID"]) ?? UUID().uuidString
        self.name = str(["name", "label", "displayName", "title"]) ?? "Environment \(self.id)"
        self.status = str(["status", "state", "connectionStatus"])
        self.type = str(["type", "kind", "mode", "connectionType"])
        self.hostname = str(["hostname", "host", "address", "url", "endpoint"])
        self.runningContainers = int(["runningContainers", "running", "containersRunning"])
        self.totalContainers = int(["totalContainers", "containerCount", "containers", "total"])
    }
}

// MARK: - Container

enum ContainerState: String, Codable {
    case running, paused, restarting, exited, created, dead, removing
    case unknown

    init(raw: String?) {
        self = ContainerState(rawValue: (raw ?? "").lowercased()) ?? .unknown
    }

    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .running:                    return Theme.Color.running
        case .paused, .restarting:        return Theme.Color.paused
        case .dead, .removing:            return Theme.Color.error
        case .exited, .created, .unknown: return Theme.Color.stopped
        }
    }

    var isRunning: Bool { self == .running }

    var sortPriority: Int {
        switch self {
        case .running:    return 0
        case .restarting: return 1
        case .paused:     return 2
        case .created:    return 3
        case .exited:     return 4
        case .dead:       return 5
        case .removing:   return 6
        case .unknown:    return 7
        }
    }
}

struct DockerContainer: Identifiable, Codable, Hashable {
    var id: String
    var names: [String]
    var image: String
    var stateRaw: String
    var status: String?
    var created: Date?
    var ports: [PortMapping]?
    var stackName: String?
    /// True when Dockhand has detected a newer image for this container.
    var updateAvailable: Bool = false
    /// Backing image digest/ID when supplied by Docker/Dockhand (helps match in-use images).
    var imageID: String? = nil

    var state: ContainerState { ContainerState(raw: stateRaw) }

    var displayName: String {
        let first = names.first ?? id
        return first.hasPrefix("/") ? String(first.dropFirst()) : first
    }

    /// Extracts health indicator from Docker status text, e.g. "Up 3 days (healthy)".
    var healthBadge: String? {
        guard let status = status?.lowercased() else { return nil }
        if status.contains("(healthy)") { return "Healthy" }
        if status.contains("(unhealthy)") { return "Unhealthy" }
        if status.contains("(health: starting)") { return "Starting" }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case names = "Names"
        case image = "Image"
        case stateRaw = "State"
        case status = "Status"
        case created = "Created"
        case ports = "Ports"
        case stackName = "stack"
    }
}

// Tolerant decoding: Dockhand may return Docker-native capitalised keys
// (Id/Names/Image/State…) or its own lower-cased shape (id/name/status…).
extension DockerContainer {
    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func str(_ keys: [String]) -> String? {
            for k in keys { if let v = try? c.decode(String.self, forKey: AnyKey(k)) { return v } }
            return nil
        }
        let parsedNames: [String]
        if let arr = try? c.decode([String].self, forKey: AnyKey("Names")) {
            parsedNames = arr
        } else if let n = str(["name", "Name"]) {
            parsedNames = [n]
        } else {
            parsedNames = []
        }
        self.image = str(["Image", "image"]) ?? "—"
        self.id = str(["Id", "id", "ID"]) ?? parsedNames.first ?? self.image
        self.names = parsedNames.isEmpty ? [self.id] : parsedNames
        self.stateRaw = str(["State", "state", "status", "Status"]) ?? "unknown"
        self.status = str(["Status", "status"])
        self.created = (try? c.decode(Date.self, forKey: AnyKey("Created")))
            ?? (try? c.decode(Date.self, forKey: AnyKey("created")))
        self.ports = (try? c.decode([PortMapping].self, forKey: AnyKey("Ports")))
            ?? (try? c.decode([PortMapping].self, forKey: AnyKey("ports")))
        if let topStack = str(["stack", "stackName", "project"]), !topStack.isEmpty {
            self.stackName = topStack
        } else if let labels = try? c.decode([String: String].self, forKey: AnyKey("Labels")) {
            let compose = labels["com.docker.compose.project"]
            let swarm = labels["com.docker.stack.namespace"]
            if let compose, !compose.isEmpty {
                self.stackName = compose
            } else if let swarm, !swarm.isEmpty {
                self.stackName = swarm
            } else {
                self.stackName = nil
            }
        } else {
            self.stackName = nil
        }
        if let b = try? c.decode(Bool.self, forKey: AnyKey("updateAvailable")) {
            self.updateAvailable = b
        } else if let b = try? c.decode(Bool.self, forKey: AnyKey("hasUpdate")) {
            self.updateAvailable = b
        } else if let b = try? c.decode(Bool.self, forKey: AnyKey("update")) {
            self.updateAvailable = b
        } else {
            self.updateAvailable = false
        }
        self.imageID = str(["ImageID", "imageId", "imageID"])
    }
}

struct PortMapping: Codable, Hashable, Identifiable {
    var id: String { "\(privatePort)-\(publicPort ?? 0)-\(type ?? "")" }
    var privatePort: Int
    var publicPort: Int?
    var type: String?

    enum CodingKeys: String, CodingKey {
        case privatePort = "PrivatePort"
        case publicPort = "PublicPort"
        case type = "Type"
    }

    init(privatePort: Int, publicPort: Int? = nil, type: String? = "tcp") {
        self.privatePort = privatePort
        self.publicPort = publicPort
        self.type = type
    }

    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.privatePort = (try? c.decode(Int.self, forKey: AnyKey("PrivatePort")))
            ?? (try? c.decode(Int.self, forKey: AnyKey("privatePort")))
            ?? 0
        self.publicPort = (try? c.decode(Int.self, forKey: AnyKey("PublicPort")))
            ?? (try? c.decode(Int.self, forKey: AnyKey("publicPort")))
        self.type = (try? c.decode(String.self, forKey: AnyKey("Type")))
            ?? (try? c.decode(String.self, forKey: AnyKey("type")))
    }

    var description: String {
        if let pub = publicPort { return "\(pub):\(privatePort)/\(type ?? "tcp")" }
        return "\(privatePort)/\(type ?? "tcp")"
    }
}

// MARK: - Container Inspect

/// Structured view over Docker / Dockhand `GET /api/containers/{id}/inspect`.
/// Parsed flexibly from JSON dictionary so minor key-casing differences across
/// Dockhand / Docker daemon versions never break the detail screen.
struct ContainerInspect: Hashable {
    struct EnvEntry: Identifiable, Hashable {
        var id: String { key }
        var key: String
        var value: String

        var isSensitive: Bool {
            let u = key.uppercased()
            return ["PASS", "SECRET", "TOKEN", "KEY", "AUTH", "CREDENTIAL", "PRIVATE"].contains { u.contains($0) }
        }
    }

    struct MountEntry: Identifiable, Hashable {
        var id: String { "\(source)->\(destination)" }
        var type: String
        var source: String
        var destination: String
        var readOnly: Bool
    }

    struct NetworkEntry: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var ipAddress: String
        var gateway: String?
    }

    var restartPolicy: String?
    var command: String?
    var workingDir: String?
    var hostname: String?
    var startedAt: String?
    var healthStatus: String?
    var env: [EnvEntry]
    var mounts: [MountEntry]
    var networks: [NetworkEntry]
    var labels: [String: String]

    static func parse(from data: Data) -> ContainerInspect? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let config = (root["Config"] ?? root["config"]) as? [String: Any] ?? [:]
        let hostConfig = (root["HostConfig"] ?? root["hostConfig"]) as? [String: Any] ?? [:]
        let stateObj = (root["State"] ?? root["state"]) as? [String: Any] ?? [:]
        let netSettings = (root["NetworkSettings"] ?? root["networkSettings"]) as? [String: Any] ?? [:]

        // Restart policy
        var restartPolicy: String?
        if let rp = (hostConfig["RestartPolicy"] ?? hostConfig["restartPolicy"]) as? [String: Any],
           let name = (rp["Name"] ?? rp["name"]) as? String, !name.isEmpty {
            restartPolicy = name
        } else if let rpStr = hostConfig["restartPolicy"] as? String {
            restartPolicy = rpStr
        }

        // Command + Entrypoint
        let entryParts = (config["Entrypoint"] ?? config["entrypoint"]) as? [String] ?? []
        let cmdParts = (config["Cmd"] ?? config["cmd"]) as? [String] ?? []
        let combined = (entryParts + cmdParts).joined(separator: " ")
        let command = combined.isEmpty ? nil : combined

        let workingDir = (config["WorkingDir"] ?? config["workingDir"]) as? String
        let hostname = (config["Hostname"] ?? config["hostname"]) as? String
        let startedAt = (stateObj["StartedAt"] ?? stateObj["startedAt"]) as? String
        let healthObj = (stateObj["Health"] ?? stateObj["health"]) as? [String: Any]
        let healthStatus = (healthObj?["Status"] ?? healthObj?["status"]) as? String

        // Environment variables
        let rawEnv = (config["Env"] ?? config["env"]) as? [String] ?? []
        let envEntries: [EnvEntry] = rawEnv.compactMap { line in
            guard let eq = line.firstIndex(of: "=") else { return nil }
            let k = String(line[..<eq])
            let v = String(line[line.index(after: eq)...])
            return k.isEmpty ? nil : EnvEntry(key: k, value: v)
        }

        // Mounts
        let rawMounts = (root["Mounts"] ?? root["mounts"]) as? [[String: Any]] ?? []
        let mounts: [MountEntry] = rawMounts.compactMap { m in
            let dst = (m["Destination"] ?? m["destination"] ?? m["Target"] ?? m["target"]) as? String ?? ""
            guard !dst.isEmpty else { return nil }
            let src = (m["Name"] ?? m["Source"] ?? m["source"]) as? String ?? "—"
            let type = (m["Type"] ?? m["type"]) as? String ?? "bind"
            let rw = (m["RW"] ?? m["rw"]) as? Bool ?? true
            return MountEntry(type: type, source: src, destination: dst, readOnly: !rw)
        }

        // Networks
        let rawNets = (netSettings["Networks"] ?? netSettings["networks"]) as? [String: Any] ?? [:]
        let networks: [NetworkEntry] = rawNets.compactMap { name, value in
            guard let dict = value as? [String: Any] else { return nil }
            let ip = (dict["IPAddress"] ?? dict["ipAddress"]) as? String ?? "—"
            let gw = (dict["Gateway"] ?? dict["gateway"]) as? String
            return NetworkEntry(name: name, ipAddress: ip.isEmpty ? "—" : ip, gateway: gw?.isEmpty == true ? nil : gw)
        }.sorted { $0.name < $1.name }

        let labels = (config["Labels"] ?? config["labels"]) as? [String: String] ?? [:]

        return ContainerInspect(
            restartPolicy: restartPolicy,
            command: command,
            workingDir: workingDir?.isEmpty == true ? nil : workingDir,
            hostname: hostname?.isEmpty == true ? nil : hostname,
            startedAt: startedAt,
            healthStatus: healthStatus,
            env: envEntries,
            mounts: mounts,
            networks: networks,
            labels: labels
        )
    }
}

// MARK: - Container actions

enum ContainerAction: String, CaseIterable, Identifiable {
    case start, stop, restart, pause, unpause, kill, remove
    var id: String { rawValue }

    var label: String { rawValue.capitalized }
    var systemImage: String {
        switch self {
        case .start:   return "play.fill"
        case .stop:    return "stop.fill"
        case .restart: return "arrow.clockwise"
        case .pause:   return "pause.fill"
        case .unpause: return "play.fill"
        case .kill:    return "bolt.fill"
        case .remove:  return "trash.fill"
        }
    }
    var isDestructive: Bool { self == .remove || self == .kill }
}

// MARK: - Container create / edit spec

struct ContainerSpec: Hashable {
    var name: String = ""
    var image: String = ""
    var restartPolicy: RestartPolicy = .unlessStopped
    var ports: [PortBinding] = []
    var env: [EnvVar] = []
    var volumes: [VolumeBinding] = []

    enum RestartPolicy: String, CaseIterable, Identifiable, Codable {
        case no, onFailure = "on-failure", always, unlessStopped = "unless-stopped"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .no:            return "No"
            case .onFailure:     return "On failure"
            case .always:        return "Always"
            case .unlessStopped: return "Unless stopped"
            }
        }
    }

    struct PortBinding: Identifiable, Hashable, Codable {
        var id = UUID()
        var host: String = ""
        var container: String = ""
        var proto: String = "tcp"
    }
    struct EnvVar: Identifiable, Hashable, Codable {
        var id = UUID()
        var key: String = ""
        var value: String = ""
    }
    struct VolumeBinding: Identifiable, Hashable, Codable {
        var id = UUID()
        var source: String = ""
        var target: String = ""
    }

    var isValid: Bool {
        !image.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func asPayload() -> [String: Any] {
        var portBindings: [String: Any] = [:]
        for p in ports where !p.container.isEmpty {
            let key = "\(p.container)/\(p.proto)"
            portBindings[key] = p.host.isEmpty ? [] : [["HostPort": p.host]]
        }
        let binds = volumes
            .filter { !$0.source.isEmpty && !$0.target.isEmpty }
            .map { "\($0.source):\($0.target)" }
        let envList = env.filter { !$0.key.isEmpty }.map { "\($0.key)=\($0.value)" }

        var payload: [String: Any] = [
            "image": image.trimmingCharacters(in: .whitespaces),
            "startAfterCreate": true,
            "restartPolicy": restartPolicy.rawValue,
            "portBindings": portBindings,
            "env": envList,
            "volumes": binds
        ]
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if !trimmedName.isEmpty {
            payload["name"] = trimmedName
        }
        return payload
    }
}

// MARK: - Stats

struct ContainerStats: Codable, Hashable {
    var containerID: String = ""
    var name: String? = nil
    var stack: String? = nil
    var cpuPercent: Double
    var memUsageBytes: Double
    var memoryRawBytes: Double? = nil
    var memoryCacheBytes: Double? = nil
    var memLimitBytes: Double
    var memoryPercentRaw: Double? = nil
    var networkRxBytes: Double? = nil
    var networkTxBytes: Double? = nil
    var blockReadBytes: Double? = nil
    var blockWriteBytes: Double? = nil

    var memPercent: Double {
        if let raw = memoryPercentRaw {
            return min(1, max(0, raw / 100))
        }
        return memLimitBytes > 0 ? min(1, max(0, memUsageBytes / memLimitBytes)) : 0
    }

    var memoryPercentValue: Double {
        memoryPercentRaw ?? (memPercent * 100)
    }

    var isNearMemoryLimit: Bool {
        memPercent >= 0.85
    }

    var hasNetworkIO: Bool {
        networkRxBytes != nil || networkTxBytes != nil
    }

    var hasBlockIO: Bool {
        blockReadBytes != nil || blockWriteBytes != nil
    }

    enum CodingKeys: String, CodingKey {
        case containerID = "id"
        case name
        case stack
        case cpuPercent
        case memUsageBytes = "memoryUsage"
        case memoryRawBytes = "memoryRaw"
        case memoryCacheBytes = "memoryCache"
        case memLimitBytes = "memoryLimit"
        case memoryPercentRaw = "memoryPercent"
        case networkRxBytes = "networkRx"
        case networkTxBytes = "networkTx"
        case blockReadBytes = "blockRead"
        case blockWriteBytes = "blockWrite"
    }

    init(
        containerID: String = "",
        name: String? = nil,
        stack: String? = nil,
        cpuPercent: Double,
        memUsageBytes: Double,
        memoryRawBytes: Double? = nil,
        memoryCacheBytes: Double? = nil,
        memLimitBytes: Double,
        memoryPercentRaw: Double? = nil,
        networkRxBytes: Double? = nil,
        networkTxBytes: Double? = nil,
        blockReadBytes: Double? = nil,
        blockWriteBytes: Double? = nil
    ) {
        self.containerID = containerID
        self.name = name
        self.stack = stack
        self.cpuPercent = cpuPercent
        self.memUsageBytes = memUsageBytes
        self.memoryRawBytes = memoryRawBytes
        self.memoryCacheBytes = memoryCacheBytes
        self.memLimitBytes = memLimitBytes
        self.memoryPercentRaw = memoryPercentRaw
        self.networkRxBytes = networkRxBytes
        self.networkTxBytes = networkTxBytes
        self.blockReadBytes = blockReadBytes
        self.blockWriteBytes = blockWriteBytes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks {
                if let v = try? c.decode(String.self, forKey: FlexKey(k)) { return v }
            }
            return nil
        }
        func dbl(_ ks: [String]) -> Double? {
            for k in ks {
                if let v = try? c.decode(Double.self, forKey: FlexKey(k)) { return v }
                if let i = try? c.decode(Int.self, forKey: FlexKey(k)) { return Double(i) }
            }
            return nil
        }
        containerID = str(["id", "Id", "ID", "containerId", "containerID"]) ?? ""
        name = str(["name", "Name", "containerName"])
        stack = str(["stack", "stackName"])
        cpuPercent = dbl(["cpuPercent", "cpu_percent"]) ?? 0
        memUsageBytes = dbl(["memoryUsage", "memUsageBytes", "memoryUsed"]) ?? 0
        memoryRawBytes = dbl(["memoryRaw"])
        memoryCacheBytes = dbl(["memoryCache"])
        memLimitBytes = dbl(["memoryLimit", "memLimitBytes"]) ?? 0
        memoryPercentRaw = dbl(["memoryPercent", "memPercent"])
        networkRxBytes = dbl(["networkRx", "netRx"])
        networkTxBytes = dbl(["networkTx", "netTx"])
        blockReadBytes = dbl(["blockRead", "blkRead"])
        blockWriteBytes = dbl(["blockWrite", "blkWrite"])
    }
}

struct ContainerIORates: Hashable, Sendable {
    var netRxBytesPerSec: Double?
    var netTxBytesPerSec: Double?
    var blockReadBytesPerSec: Double?
    var blockWriteBytesPerSec: Double?

    var hasNetworkRates: Bool { netRxBytesPerSec != nil || netTxBytesPerSec != nil }
    var hasBlockRates: Bool { blockReadBytesPerSec != nil || blockWriteBytesPerSec != nil }

    static func diff(from previous: ContainerStats, to current: ContainerStats, elapsed: TimeInterval) -> ContainerIORates {
        guard elapsed > 0.2 else { return ContainerIORates() }
        func rate(_ prev: Double?, _ curr: Double?) -> Double? {
            guard let prev, let curr else { return nil }
            return max(0, curr - prev) / elapsed
        }
        return ContainerIORates(
            netRxBytesPerSec: rate(previous.networkRxBytes, current.networkRxBytes),
            netTxBytesPerSec: rate(previous.networkTxBytes, current.networkTxBytes),
            blockReadBytesPerSec: rate(previous.blockReadBytes, current.blockReadBytes),
            blockWriteBytesPerSec: rate(previous.blockWriteBytes, current.blockWriteBytes)
        )
    }
}

// MARK: - Host usage (aggregated live metrics)

struct HostUsage: Hashable {
    /// Host-relative CPU percentage (0–100). Never divide by core count.
    var cpuPercent: Double
    /// Optional host-relative memory percentage (0–100) from Dockhand metrics.
    var memPercent: Double? = nil
    var memUsedBytes: Double
    var memTotalBytes: Double
    /// Per-container live CPU% keyed by container ID, for compact list badges.
    var perContainerCPU: [String: Double] = [:]
    /// Per-container full stats keyed by container ID.
    var perContainerStats: [String: ContainerStats] = [:]

    var cpuFraction: Double { min(1, max(0, cpuPercent / 100)) }
    var memFraction: Double {
        if let memPercent {
            return min(1, max(0, memPercent / 100))
        }
        return memTotalBytes > 0 ? min(1, max(0, memUsedBytes / memTotalBytes)) : 0
    }
    var memPercentValue: Double { memPercent ?? (memFraction * 100) }
}

// MARK: - Dockhand dashboard stats

struct DashboardEnvironmentStats: Identifiable, Decodable, Hashable, Sendable {
    struct ContainerCounts: Decodable, Hashable, Sendable {
        var total: Int = 0
        var running: Int = 0
        var stopped: Int = 0
        var paused: Int = 0
        var restarting: Int = 0
        var unhealthy: Int = 0
        var pendingUpdates: Int = 0

        init(
            total: Int = 0,
            running: Int = 0,
            stopped: Int = 0,
            paused: Int = 0,
            restarting: Int = 0,
            unhealthy: Int = 0,
            pendingUpdates: Int = 0
        ) {
            self.total = total
            self.running = running
            self.stopped = stopped
            self.paused = paused
            self.restarting = restarting
            self.unhealthy = unhealthy
            self.pendingUpdates = pendingUpdates
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            func intv(_ ks: [String]) -> Int {
                for k in ks {
                    if let v = try? c.decode(Int.self, forKey: FlexKey(k)) { return v }
                    if let d = try? c.decode(Double.self, forKey: FlexKey(k)) { return Int(d) }
                }
                return 0
            }
            total = intv(["total"])
            running = intv(["running"])
            stopped = intv(["stopped"])
            paused = intv(["paused"])
            restarting = intv(["restarting"])
            unhealthy = intv(["unhealthy"])
            pendingUpdates = intv(["pendingUpdates", "pending_updates"])
        }
    }

    struct ResourceSummary: Decodable, Hashable, Sendable {
        var total: Int = 0
        var totalSize: Double = 0

        init(total: Int = 0, totalSize: Double = 0) {
            self.total = total
            self.totalSize = totalSize
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            total = (try? c.decode(Int.self, forKey: FlexKey("total")))
                ?? (try? c.decode(Double.self, forKey: FlexKey("total"))).map { Int($0) }
                ?? 0
            totalSize = (try? c.decode(Double.self, forKey: FlexKey("totalSize")))
                ?? (try? c.decode(Int.self, forKey: FlexKey("totalSize"))).map { Double($0) }
                ?? 0
        }
    }

    struct NetworkSummary: Decodable, Hashable, Sendable {
        var total: Int = 0

        init(total: Int = 0) {
            self.total = total
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            total = (try? c.decode(Int.self, forKey: FlexKey("total")))
                ?? (try? c.decode(Double.self, forKey: FlexKey("total"))).map { Int($0) }
                ?? 0
        }
    }

    struct StackSummary: Decodable, Hashable, Sendable {
        var total: Int = 0
        var running: Int = 0
        var stopped: Int = 0
        var partial: Int = 0

        init(total: Int = 0, running: Int = 0, stopped: Int = 0, partial: Int = 0) {
            self.total = total
            self.running = running
            self.stopped = stopped
            self.partial = partial
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            func intv(_ k: String) -> Int {
                (try? c.decode(Int.self, forKey: FlexKey(k)))
                    ?? (try? c.decode(Double.self, forKey: FlexKey(k))).map { Int($0) }
                    ?? 0
            }
            total = intv("total")
            running = intv("running")
            stopped = intv("stopped")
            partial = intv("partial")
        }
    }

    struct HostMetrics: Decodable, Hashable, Sendable {
        var cpuPercent: Double = 0
        var memoryPercent: Double = 0
        var memoryTotal: Double = 0
        var memoryUsed: Double = 0

        init(cpuPercent: Double = 0, memoryPercent: Double = 0, memoryTotal: Double = 0, memoryUsed: Double = 0) {
            self.cpuPercent = cpuPercent
            self.memoryPercent = memoryPercent
            self.memoryTotal = memoryTotal
            self.memoryUsed = memoryUsed
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            func dbl(_ k: String) -> Double {
                (try? c.decode(Double.self, forKey: FlexKey(k)))
                    ?? (try? c.decode(Int.self, forKey: FlexKey(k))).map { Double($0) }
                    ?? 0
            }
            cpuPercent = dbl("cpuPercent")
            memoryPercent = dbl("memoryPercent")
            memoryTotal = dbl("memoryTotal")
            memoryUsed = dbl("memoryUsed")
        }
    }

    struct LoadingFlags: Decodable, Hashable, Sendable {
        var containers: Bool = false
        var images: Bool = false
        var volumes: Bool = false
        var networks: Bool = false
        var stacks: Bool = false
        var diskUsage: Bool = false
        var topContainers: Bool = false

        var hasAnyLoading: Bool {
            containers || images || volumes || networks || stacks || diskUsage || topContainers
        }

        init(
            containers: Bool = false,
            images: Bool = false,
            volumes: Bool = false,
            networks: Bool = false,
            stacks: Bool = false,
            diskUsage: Bool = false,
            topContainers: Bool = false
        ) {
            self.containers = containers
            self.images = images
            self.volumes = volumes
            self.networks = networks
            self.stacks = stacks
            self.diskUsage = diskUsage
            self.topContainers = topContainers
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: FlexKey.self)
            func flag(_ key: String) -> Bool {
                (try? c.decode(Bool.self, forKey: FlexKey(key))) ?? false
            }
            containers = flag("containers")
            images = flag("images")
            volumes = flag("volumes")
            networks = flag("networks")
            stacks = flag("stacks")
            diskUsage = flag("diskUsage")
            topContainers = flag("topContainers")
        }
    }

    var id: String
    var name: String = ""
    var host: String? = nil
    var connectionType: String? = nil
    var icon: String? = nil
    var online: Bool = true
    var containers: ContainerCounts = .init()
    var images: ResourceSummary = .init()
    var volumes: ResourceSummary = .init()
    var networks: NetworkSummary = .init()
    var stacks: StackSummary = .init()
    var containersSize: Double = 0
    var buildCacheSize: Double = 0
    var metrics: HostMetrics = .init()
    var loading: LoadingFlags? = nil

    // Non-persisted JSON key presence flags (default true so aggregate, demo,
    // and manually-built instances adopt all fields). Excluded from Equatable/Hashable.
    var containersPresent = true
    var imagesPresent = true
    var volumesPresent = true
    var networksPresent = true
    var stacksPresent = true
    var containersSizePresent = true
    var buildCacheSizePresent = true

    static func == (lhs: DashboardEnvironmentStats, rhs: DashboardEnvironmentStats) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.host == rhs.host
            && lhs.connectionType == rhs.connectionType
            && lhs.icon == rhs.icon
            && lhs.online == rhs.online
            && lhs.containers == rhs.containers
            && lhs.images == rhs.images
            && lhs.volumes == rhs.volumes
            && lhs.networks == rhs.networks
            && lhs.stacks == rhs.stacks
            && lhs.containersSize == rhs.containersSize
            && lhs.buildCacheSize == rhs.buildCacheSize
            && lhs.metrics == rhs.metrics
            && lhs.loading == rhs.loading
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(host)
        hasher.combine(connectionType)
        hasher.combine(icon)
        hasher.combine(online)
        hasher.combine(containers)
        hasher.combine(images)
        hasher.combine(volumes)
        hasher.combine(networks)
        hasher.combine(stacks)
        hasher.combine(containersSize)
        hasher.combine(buildCacheSize)
        hasher.combine(metrics)
        hasher.combine(loading)
    }

    /// True once real host metrics have landed (distinguishes early stub
    /// events from measured CPU/memory samples).
    var hasMetrics: Bool {
        metrics.memoryTotal > 0 || metrics.memoryUsed > 0 || metrics.cpuPercent > 0 || metrics.memoryPercent > 0
    }

    /// True when count/size fields are resolved (`loading` absent or all flags false).
    /// False on Dockhand `environments`/`partial` SSE frames whose counts are still loading.
    var isCountsResolved: Bool {
        !(loading?.hasAnyLoading ?? false)
    }

    /// Merges an incoming SSE/JSON update with a previously stored snapshot.
    /// Adopts each resource/size field whenever the incoming JSON frame carried
    /// that key (so partial SSE frames delivering images and stacks separately
    /// accumulate cleanly without absent fields wiping good values).
    func merged(with incoming: DashboardEnvironmentStats) -> DashboardEnvironmentStats {
        var result = self
        if !incoming.name.isEmpty { result.name = incoming.name }
        if let host = incoming.host, !host.isEmpty { result.host = host }
        if let type = incoming.connectionType, !type.isEmpty { result.connectionType = type }
        if let icon = incoming.icon, !icon.isEmpty { result.icon = icon }
        result.online = incoming.online
        if incoming.hasMetrics || !incoming.online {
            result.metrics = incoming.metrics
        }
        if incoming.containersPresent     { result.containers     = incoming.containers }
        if incoming.imagesPresent         { result.images         = incoming.images }
        if incoming.volumesPresent        { result.volumes        = incoming.volumes }
        if incoming.networksPresent       { result.networks       = incoming.networks }
        if incoming.stacksPresent         { result.stacks         = incoming.stacks }
        if incoming.containersSizePresent { result.containersSize = incoming.containersSize }
        if incoming.buildCacheSizePresent { result.buildCacheSize = incoming.buildCacheSize }
        if let ld = incoming.loading      { result.loading        = ld }
        return result
    }

    var needsAttention: Bool {
        !online || containers.unhealthy > 0 || containers.pendingUpdates > 0
    }

    var attentionPriority: Int {
        if !online { return 0 }
        if containers.unhealthy > 0 { return 1 }
        if containers.pendingUpdates > 0 { return 2 }
        return 3
    }

    /// Host-relative CPU fraction (0...1). Never divide by core count.
    var cpuFraction: Double {
        min(1, max(0, metrics.cpuPercent / 100.0))
    }

    var memFraction: Double {
        if metrics.memoryPercent > 0 {
            return min(1, max(0, metrics.memoryPercent / 100.0))
        }
        return metrics.memoryTotal > 0 ? min(1, max(0, metrics.memoryUsed / metrics.memoryTotal)) : 0
    }

    var memPercentValue: Double {
        metrics.memoryPercent > 0 ? metrics.memoryPercent : (memFraction * 100.0)
    }

    init(
        id: String,
        name: String = "",
        host: String? = nil,
        connectionType: String? = nil,
        icon: String? = nil,
        online: Bool = true,
        containers: ContainerCounts = .init(),
        images: ResourceSummary = .init(),
        volumes: ResourceSummary = .init(),
        networks: NetworkSummary = .init(),
        stacks: StackSummary = .init(),
        containersSize: Double = 0,
        buildCacheSize: Double = 0,
        metrics: HostMetrics = .init(),
        loading: LoadingFlags? = nil
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.connectionType = connectionType
        self.icon = icon
        self.online = online
        self.containers = containers
        self.images = images
        self.volumes = volumes
        self.networks = networks
        self.stacks = stacks
        self.containersSize = containersSize
        self.buildCacheSize = buildCacheSize
        self.metrics = metrics
        self.loading = loading
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks {
                if let v = try? c.decode(String.self, forKey: FlexKey(k)), !v.isEmpty { return v }
            }
            return nil
        }
        if let s = try? c.decode(String.self, forKey: FlexKey("id")) {
            id = s
        } else if let i = try? c.decode(Int.self, forKey: FlexKey("id")) {
            id = String(i)
        } else {
            id = ""
        }
        name = str(["name"]) ?? ""
        host = str(["host", "hostname", "url"])
        connectionType = str(["connectionType", "type"])
        icon = str(["icon"])
        online = (try? c.decode(Bool.self, forKey: FlexKey("online"))) ?? true

        let containersDecoded = try? c.decode(ContainerCounts.self, forKey: FlexKey("containers"))
        containers = containersDecoded ?? .init()
        containersPresent = (containersDecoded != nil)

        let imagesDecoded = try? c.decode(ResourceSummary.self, forKey: FlexKey("images"))
        images = imagesDecoded ?? .init()
        imagesPresent = (imagesDecoded != nil)

        let volumesDecoded = try? c.decode(ResourceSummary.self, forKey: FlexKey("volumes"))
        volumes = volumesDecoded ?? .init()
        volumesPresent = (volumesDecoded != nil)

        let networksDecoded = try? c.decode(NetworkSummary.self, forKey: FlexKey("networks"))
        networks = networksDecoded ?? .init()
        networksPresent = (networksDecoded != nil)

        let stacksDecoded = try? c.decode(StackSummary.self, forKey: FlexKey("stacks"))
        stacks = stacksDecoded ?? .init()
        stacksPresent = (stacksDecoded != nil)

        let containersSizeDecoded = (try? c.decode(Double.self, forKey: FlexKey("containersSize")))
            ?? (try? c.decode(Int.self, forKey: FlexKey("containersSize"))).map { Double($0) }
        containersSize = containersSizeDecoded ?? 0
        containersSizePresent = (containersSizeDecoded != nil)

        let buildCacheSizeDecoded = (try? c.decode(Double.self, forKey: FlexKey("buildCacheSize")))
            ?? (try? c.decode(Int.self, forKey: FlexKey("buildCacheSize"))).map { Double($0) }
        buildCacheSize = buildCacheSizeDecoded ?? 0
        buildCacheSizePresent = (buildCacheSizeDecoded != nil)

        metrics = (try? c.decode(HostMetrics.self, forKey: FlexKey("metrics"))) ?? .init()
        loading = try? c.decode(LoadingFlags.self, forKey: FlexKey("loading"))
    }
}

// MARK: - System info / dashboard

struct SystemInfo: Codable, Hashable {
    var containersRunning: Int
    var containersStopped: Int
    var imagesCount: Int
    var cpuCount: Int
    var memTotalBytes: Double
    var dockerVersion: String?
    var osName: String?

    enum CodingKeys: String, CodingKey {
        case containersRunning = "ContainersRunning"
        case containersStopped = "ContainersStopped"
        case imagesCount = "Images"
        case cpuCount = "NCPU"
        case memTotalBytes = "MemTotal"
        case dockerVersion = "ServerVersion"
        case osName = "OperatingSystem"
    }
}

// MARK: - Image / Volume / Network

struct DockerImage: Identifiable, Codable, Hashable {
    var id: String
    var repoTags: [String]?
    var sizeBytes: Double
    var created: Date?
    var containerCount: Int? = nil
    var inUse: Bool? = nil

    var displayTag: String { repoTags?.first(where: { $0 != "<none>:<none>" }) ?? "<none>" }
    var isDangling: Bool { displayTag == "<none>" }

    var repository: String {
        guard let colon = displayTag.lastIndex(of: ":") else { return displayTag }
        return String(displayTag[..<colon])
    }

    var tag: String? {
        guard !isDangling, let colon = displayTag.lastIndex(of: ":") else { return nil }
        return String(displayTag[displayTag.index(after: colon)...])
    }

    var shortID: String {
        String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12))
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case repoTags = "RepoTags"
        case sizeBytes = "Size"
        case created = "Created"
    }
}

struct DockerVolume: Identifiable, Codable, Hashable {
    var name: String
    var driver: String?
    var mountpoint: String?
    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case driver = "Driver"
        case mountpoint = "Mountpoint"
    }
}

// Shared tolerant coding key — lets a decoder read either Docker-native
// capitalised keys (Dockhand proxy / Portainer / Docker Engine) or Dockhand's
// own lower-cased shape, the same way DockerContainer already does.
fileprivate struct FlexKey: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension DockerImage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks { if let v = try? c.decode(String.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        func dbl(_ ks: [String]) -> Double? {
            for k in ks { if let v = try? c.decode(Double.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        self.id = str(["Id", "id", "ID"]) ?? ""
        self.repoTags = (try? c.decode([String].self, forKey: FlexKey("RepoTags")))
            ?? (try? c.decode([String].self, forKey: FlexKey("repoTags")))
        self.sizeBytes = dbl(["Size", "sizeBytes", "size"]) ?? 0
        self.created = (try? c.decode(Date.self, forKey: FlexKey("Created")))
            ?? (try? c.decode(Date.self, forKey: FlexKey("created")))
        func intv(_ ks: [String]) -> Int? {
            for k in ks { if let v = try? c.decode(Int.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        func boolv(_ ks: [String]) -> Bool? {
            for k in ks { if let v = try? c.decode(Bool.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        self.containerCount = intv(["Containers", "containers", "containerCount"])
        self.inUse = boolv(["inUse", "in_use", "used"])
    }
}

extension DockerVolume {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks { if let v = try? c.decode(String.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        self.name = str(["Name", "name"]) ?? ""
        self.driver = str(["Driver", "driver"])
        self.mountpoint = str(["Mountpoint", "mountpoint"])
    }
}

struct DockerNetwork: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var driver: String?
    var scope: String?
    var subnet: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case driver = "Driver"
        case scope = "Scope"
        case subnet = "Subnet"
    }

    var isBuiltIn: Bool {
        ["bridge", "host", "none"].contains(name)
    }
}

extension DockerNetwork {
    private struct IPAMBlock: Decodable {
        struct ConfigEntry: Decodable {
            let Subnet: String?
        }
        let Config: [ConfigEntry]?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks { if let v = try? c.decode(String.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        self.id = str(["Id", "id", "ID"]) ?? ""
        self.name = str(["Name", "name"]) ?? ""
        self.driver = str(["Driver", "driver"])
        self.scope = str(["Scope", "scope"])
        if let direct = str(["Subnet", "subnet"]), !direct.isEmpty {
            self.subnet = direct
        } else {
            let ipam = (try? c.decode(IPAMBlock.self, forKey: FlexKey("IPAM")))
                ?? (try? c.decode(IPAMBlock.self, forKey: FlexKey("ipam")))
            self.subnet = ipam?.Config?.compactMap(\.Subnet).first(where: { !$0.isEmpty })
        }
    }
}

// MARK: - Stack (Compose)

struct ComposeStack: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var statusRaw: String?
    var serviceCount: Int?
    var composeYAML: String?

    var state: ContainerState {
        switch (statusRaw ?? "").lowercased() {
        case let s where s.contains("run") || s.contains("active") || s == "1": return .running
        case let s where s.contains("partial"): return .paused
        default: return .exited
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case statusRaw = "status"
        case serviceCount = "serviceCount"
        case composeYAML = "compose"
    }
}

extension ComposeStack {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: FlexKey.self)
        func str(_ ks: [String]) -> String? {
            for k in ks { if let v = try? c.decode(String.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        func intv(_ ks: [String]) -> Int? {
            for k in ks { if let v = try? c.decode(Int.self, forKey: FlexKey(k)) { return v } }
            return nil
        }
        let nm = str(["name", "Name"]) ?? ""
        self.name = nm
        // Dockhand's stack objects key on name and omit a separate id.
        self.id = str(["id", "Id", "ID"]) ?? nm
        self.statusRaw = str(["status", "Status", "state", "State"])
        self.serviceCount = intv(["serviceCount", "services", "ServiceCount"])
        self.composeYAML = str(["compose", "Compose", "composeYAML"])
    }
}

// MARK: - Prune result

struct PruneSummary: Hashable {
    var reclaimedBytes: Double
    var removedCount: Int
}

// MARK: - ANSI Sanitizer

enum ANSISanitizer {
    /// Strips CSI / OSC ANSI escape sequences and carriage returns from container
    /// log and terminal streams so output renders cleanly in monospaced SwiftUI Text.
    static func strip(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
        // Strip CSI sequences: ESC [ ... final byte (@ through ~)
        if let regex = csiRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        return result
    }

    private static let csiRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\u{001B}(?:\[[0-9;?]*[ -/]*[@-~]|\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\))"#
    )
}

// MARK: - Formatting helpers

enum Format {
    static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, value), i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return String(format: i == 0 ? "%.0f %@" : "%.1f %@", v, units[i])
    }

    static func bytesPerSecond(_ value: Double) -> String {
        "\(bytes(value))/s"
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", max(0, fraction) * 100)
    }

    static func cpu(_ percent: Double) -> String {
        if percent < 0.1 && percent > 0 { return "<0.1%" }
        if percent < 10 { return String(format: "%.1f%%", percent) }
        return String(format: "%.0f%%", percent)
    }
}
