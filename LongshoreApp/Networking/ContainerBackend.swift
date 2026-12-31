import Foundation
import Security

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL
    case notAuthenticated
    case rateLimited
    case unsupported(String)
    case http(Int, String?)
    case decoding(String)
    case interrupted(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:             return "The server URL is invalid."
        case .notAuthenticated:       return "Authentication failed. Check your username/password or API token."
        case .rateLimited:            return "Too many login attempts. Wait a minute and try again."
        case .unsupported(let m):     return m
        case .http(let code, let m):  return "Server returned \(code).\(m.map { " \($0)" } ?? "")"
        case .decoding(let m):        return "Couldn't read the server response. \(m)"
        case .interrupted:            return "Connection was interrupted while the operation was running."
        case .transport(let m):       return m
        }
    }
}

extension Error {
    /// True when an error reflects client suspension, cancellation, screen-lock,
    /// or transient socket drop rather than an explicit server-side rejection.
    var isBackgroundInterruption: Bool {
        if self is CancellationError { return true }
        if let apiError = self as? APIError, case .interrupted = apiError {
            return true
        }
        if let urlError = self as? URLError {
            switch urlError.code {
            case .cancelled,
                 .timedOut,
                 .networkConnectionLost,
                 .notConnectedToInternet,
                 .backgroundSessionWasDisconnected,
                 .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        return false
    }
}

// MARK: - Backend capabilities

struct BackendCapabilities: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let multiHost        = BackendCapabilities(rawValue: 1 << 0)
    static let stacksRead       = BackendCapabilities(rawValue: 1 << 1)
    static let stacksWrite      = BackendCapabilities(rawValue: 1 << 2)
    static let stackUpdate      = BackendCapabilities(rawValue: 1 << 3)
    static let containerUpdates = BackendCapabilities(rawValue: 1 << 4)
    static let exec             = BackendCapabilities(rawValue: 1 << 5)
    static let logs             = BackendCapabilities(rawValue: 1 << 6)
    static let systemPrune      = BackendCapabilities(rawValue: 1 << 7)

    static let dockhand: BackendCapabilities = [
        .multiHost, .stacksRead, .stacksWrite, .stackUpdate,
        .containerUpdates, .exec, .logs, .systemPrune
    ]

    static let portainer: BackendCapabilities = [
        .multiHost, .stacksRead, .stacksWrite, .stackUpdate,
        .exec, .logs, .systemPrune
    ]

    static let dockerEngine: BackendCapabilities = [
        .stacksRead, .exec, .logs, .systemPrune
    ]
}

// MARK: - Container backend protocol

protocol ContainerBackend: AnyObject, Sendable {
    var server: Server { get }
    var isDemo: Bool { get }
    var environmentID: String { get }
    var capabilities: BackendCapabilities { get }

    // Auth
    func authenticate() async throws
    func logout() async throws

    // Environments & System
    func environments() async throws -> [DockerEnvironment]
    func systemInfo() async throws -> SystemInfo
    func systemPrune() async throws -> PruneSummary

    // Containers
    func containers() async throws -> [DockerContainer]
    func stats(for id: String) async throws -> ContainerStats
    func inspectContainer(id: String) async throws -> ContainerInspect?
    func perform(_ action: ContainerAction, on id: String) async throws
    @discardableResult
    func createContainer(_ spec: ContainerSpec) async throws -> String?

    // Images
    func images() async throws -> [DockerImage]
    func pullImage(_ reference: String) async throws
    func removeImage(id: String) async throws
    func pruneImages(all: Bool) async throws -> PruneSummary

    // Volumes & Networks
    func volumes() async throws -> [DockerVolume]
    func removeVolume(name: String) async throws
    func pruneVolumes() async throws -> PruneSummary
    func networks() async throws -> [DockerNetwork]
    func removeNetwork(id: String) async throws

    // Stacks
    func stacks() async throws -> [ComposeStack]
    func setStack(_ name: String, running: Bool) async throws
    func restartStack(_ name: String) async throws
    func updateStack(_ name: String) async throws
    func stackCompose(name: String) async throws -> String
    func saveStackCompose(name: String, yaml: String) async throws

    // Metrics
    var supportsDashboardStatsStream: Bool { get }
    func dashboardStatsStream() -> AsyncThrowingStream<DashboardEnvironmentStats, Error>?
    func dashboardStats() async throws -> DashboardEnvironmentStats?
    func allDashboardStats() async throws -> [DashboardEnvironmentStats]
    func containerStatsAll() async throws -> [ContainerStats]
    func hostCPUCount() async throws -> Int?
    func hostUsage(running: [String]) async throws -> HostUsage

    // Updates
    func pendingUpdateTargets() async throws -> (ids: Set<String>, names: Set<String>)?
    func checkForUpdates() async throws
    func updateContainer(id: String) async throws
    func updateAllContainers() async throws

    // Streaming
    func makeLogStream(containerID: String) -> LogStream
    func makeExecStream(containerID: String) -> ExecStream
}

extension ContainerBackend {
    var supportsDashboardStatsStream: Bool { false }
    func dashboardStatsStream() -> AsyncThrowingStream<DashboardEnvironmentStats, Error>? { nil }
    func dashboardStats() async throws -> DashboardEnvironmentStats? { nil }
    func allDashboardStats() async throws -> [DashboardEnvironmentStats] { [] }
    func containerStatsAll() async throws -> [ContainerStats] { [] }
    func hostCPUCount() async throws -> Int? { nil }
    func pendingUpdateTargets() async throws -> (ids: Set<String>, names: Set<String>)? { nil }

    /// Aggregates CPU% and memory from per-container stats with bounded
    /// concurrency (at most 6 in-flight requests) so large hosts don't stall.
    /// Used by Portainer and Docker Engine backends (Dockhand overrides this
    /// with `/api/dashboard/stats` + `/api/containers/stats`).
    func hostUsage(running: [String]) async throws -> HostUsage {
        if isDemo {
            return SampleData.hostUsage(for: environmentID)
        }
        var cpu = 0.0, memUsed = 0.0, memTotal = 0.0
        var perCPU: [String: Double] = [:]
        var perStats: [String: ContainerStats] = [:]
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
                    perStats[id] = stats
                }
                if index < running.count {
                    let nextID = running[index]
                    index += 1
                    group.addTask { (nextID, try? await self.stats(for: nextID)) }
                }
            }
        }
        let cores = cpu > 0 ? Double(max((try? await systemInfo().cpuCount) ?? 1, 1)) : 1.0
        let normalizedCPU = cpu / cores
        return HostUsage(
            cpuPercent: normalizedCPU,
            memPercent: nil,
            memUsedBytes: memUsed,
            memTotalBytes: memTotal,
            perContainerCPU: perCPU,
            perContainerStats: perStats
        )
    }
}

// MARK: - Serialized re-auth coordinator

/// Prevents concurrent 401 responses from triggering a login stampede against
/// auth endpoints (which could hit login rate limiters).
actor ReauthGate {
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

// MARK: - TLS handling (certificate pinning, mTLS client certs, opt-in blanket bypass)

enum NetworkSession {
    static func make(
        _ config: URLSessionConfiguration,
        server: Server,
        clientIdentityData: Data? = nil,
        clientIdentityPassphrase: String? = nil
    ) -> URLSession {
        let hasClientCert = clientIdentityData != nil && !(clientIdentityData?.isEmpty ?? true)
        if server.pinnedCertificatePEM.isEmpty && !server.allowInsecureTLS && !hasClientCert {
            return URLSession(configuration: config)
        }
        let delegate = PinningTLSDelegate(
            pinnedPEM: server.pinnedCertificatePEM,
            allowInsecure: server.allowInsecureTLS,
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase ?? ""
        )
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
}

final class PinningTLSDelegate: NSObject, URLSessionDelegate {
    private let pinned: [SecCertificate]
    private let allowInsecure: Bool
    private let clientIdentity: (SecIdentity, [SecCertificate])?

    init(
        pinnedPEM: String,
        allowInsecure: Bool,
        clientIdentityData: Data? = nil,
        clientIdentityPassphrase: String = ""
    ) {
        self.pinned = PinningTLSDelegate.certificates(fromPEM: pinnedPEM)
        self.allowInsecure = allowInsecure
        if let clientIdentityData, !clientIdentityData.isEmpty {
            self.clientIdentity = PinningTLSDelegate.loadClientIdentity(
                from: clientIdentityData,
                passphrase: clientIdentityPassphrase
            )
        } else {
            self.clientIdentity = nil
        }
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodClientCertificate {
            if let (identity, chain) = clientIdentity {
                let credential = URLCredential(identity: identity, certificates: chain, persistence: .forSession)
                completionHandler(.useCredential, credential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }

        guard method == NSURLAuthenticationMethodServerTrust,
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

    static func certificates(fromPEM pem: String) -> [SecCertificate] {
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

    static func loadClientIdentity(from p12Data: Data, passphrase: String) -> (SecIdentity, [SecCertificate])? {
        let options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        var rawItems: CFArray?
        let status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &rawItems)
        guard status == errSecSuccess,
              let items = rawItems as? [[String: Any]],
              let first = items.first,
              let identityObj = first[kSecImportItemIdentity as String] else {
            return nil
        }
        let cfObj = identityObj as CFTypeRef
        guard CFGetTypeID(cfObj) == SecIdentityGetTypeID() else {
            return nil
        }
        let identity = cfObj as! SecIdentity
        let chain = (first[kSecImportItemCertChain as String] as? [SecCertificate]) ?? []
        return (identity, chain)
    }
}
