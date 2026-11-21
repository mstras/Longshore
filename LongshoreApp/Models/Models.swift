import SwiftUI

// MARK: - Server (a configured Dockhand instance)

enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case apiToken
    case credentials
    var id: String { rawValue }
    var label: String {
        switch self {
        case .apiToken:    return "API Token"
        case .credentials: return "Username & Password"
        }
    }
}

/// Non-secret metadata about a configured Dockhand server.
/// The actual token / password is stored separately in the Keychain.
struct Server: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var authMethod: AuthMethod = .apiToken
    var username: String = ""
    /// Allow self-signed / internal TLS certs (common on homelab setups).
    /// Prefer `pinnedCertificatePEM` over this; this is a last-resort blanket bypass.
    var allowInsecureTLS: Bool = false
    /// Optional PEM certificate (leaf or CA) to pin. When set, TLS is validated
    /// strictly against this cert only — a safe way to trust a self-signed server.
    var pinnedCertificatePEM: String = ""
    /// Selected environment id within Dockhand (multi-host). Empty = default/local.
    var selectedEnvironmentID: String = ""

    var baseURL: URL? { URL(string: urlString) }

    var displayHost: String {
        guard let host = baseURL?.host else { return urlString }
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

    init(id: String, name: String, status: String? = nil, type: String? = nil,
         hostname: String? = nil, runningContainers: Int? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.type = type
        self.hostname = hostname
        self.runningContainers = runningContainers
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
        self.runningContainers = int(["runningContainers", "running", "containerCount", "containers"])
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
        case .running:                   return Theme.Color.running
        case .paused, .restarting:       return Theme.Color.paused
        case .dead, .removing:           return Theme.Color.error
        case .exited, .created, .unknown: return Theme.Color.stopped
        }
    }

    var isRunning: Bool { self == .running }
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

    var state: ContainerState { ContainerState(raw: stateRaw) }

    var displayName: String {
        let first = names.first ?? id
        return first.hasPrefix("/") ? String(first.dropFirst()) : first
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
// This decoder accepts either so the container list always populates.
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
        // Parse names and image first so a missing id can fall back to a STABLE
        // value (the name/image) instead of a random UUID — a fresh UUID each
        // reload would churn ForEach identity and tear down every row.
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
        self.stackName = str(["stack", "stackName", "project"])
        if let b = try? c.decode(Bool.self, forKey: AnyKey("updateAvailable")) {
            self.updateAvailable = b
        } else if let b = try? c.decode(Bool.self, forKey: AnyKey("hasUpdate")) {
            self.updateAvailable = b
        } else if let b = try? c.decode(Bool.self, forKey: AnyKey("update")) {
            self.updateAvailable = b
        } else {
            self.updateAvailable = false
        }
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

    var description: String {
        if let pub = publicPort { return "\(pub):\(privatePort)/\(type ?? "tcp")" }
        return "\(privatePort)/\(type ?? "tcp")"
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

/// User-editable specification for creating (or recreating) a container.
/// Maps loosely onto the Docker create payload; adjust `asPayload` to match
/// Dockhand's exact schema if needed.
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

    /// Build Dockhand's documented create payload (name/image/startAfterCreate/
    /// portBindings). env, volumes, and restartPolicy follow the same camelCase
    /// style but aren't spelled out in the public docs — adjust if your instance
    /// names them differently.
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
            "image": image,
            "startAfterCreate": true,
            "restartPolicy": restartPolicy.rawValue,
            "portBindings": portBindings,
            "env": envList,
            "volumes": binds
        ]
        if !name.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["name"] = name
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

    // Dockhand stats JSON: { "cpuPercent", "memoryUsage", "memoryLimit", "memoryPercent", ... }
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

    var memFraction: Double { memTotalBytes > 0 ? memUsedBytes / memTotalBytes : 0 }
    /// CPU as a 0...1 fraction of total capacity (cpuCount * 100%).
    func cpuFraction(cpuCount: Int) -> Double {
        let cap = Double(max(cpuCount, 1)) * 100
        return min(1, cpuPercent / cap)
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

    var displayTag: String { repoTags?.first(where: { $0 != "<none>:<none>" }) ?? "<none>" }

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

struct DockerNetwork: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var driver: String?
    var scope: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case driver = "Driver"
        case scope = "Scope"
    }
}

// MARK: - Stack (Compose)

struct ComposeStack: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var statusRaw: String?
    var serviceCount: Int?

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
    }
}

// MARK: - Formatting helpers

enum Format {
    static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = value, i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return String(format: i == 0 ? "%.0f %@" : "%.1f %@", v, units[i])
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", fraction * 100)
    }
}
