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
    var cpuPercent: Double
    var memUsageBytes: Double
    var memLimitBytes: Double

    var memPercent: Double {
        memLimitBytes > 0 ? (memUsageBytes / memLimitBytes) : 0
    }

    enum CodingKeys: String, CodingKey {
        case cpuPercent
        case memUsageBytes = "memoryUsage"
        case memLimitBytes = "memoryLimit"
    }

    init(cpuPercent: Double, memUsageBytes: Double, memLimitBytes: Double) {
        self.cpuPercent = cpuPercent
        self.memUsageBytes = memUsageBytes
        self.memLimitBytes = memLimitBytes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cpuPercent = (try? c.decode(Double.self, forKey: .cpuPercent)) ?? 0
        memUsageBytes = (try? c.decode(Double.self, forKey: .memUsageBytes)) ?? 0
        memLimitBytes = (try? c.decode(Double.self, forKey: .memLimitBytes)) ?? 0
    }
}

// MARK: - Host usage (aggregated live metrics)

struct HostUsage: Hashable {
    var cpuPercent: Double      // summed container CPU %
    var memUsedBytes: Double
    var memTotalBytes: Double
    /// Per-container live CPU% keyed by container ID, for compact list badges.
    var perContainerCPU: [String: Double] = [:]

    var memFraction: Double { memTotalBytes > 0 ? min(1, memUsedBytes / memTotalBytes) : 0 }
    /// CPU as a 0...1 fraction of total capacity (cpuCount * 100%).
    func cpuFraction(cpuCount: Int) -> Double {
        let cap = Double(max(cpuCount, 1)) * 100
        return min(1, max(0, cpuPercent / cap))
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

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", max(0, fraction) * 100)
    }

    static func cpu(_ percent: Double) -> String {
        if percent < 0.1 && percent > 0 { return "<0.1%" }
        if percent < 10 { return String(format: "%.1f%%", percent) }
        return String(format: "%.0f%%", percent)
    }
}
