import SwiftUI
import Observation

enum AppTab: Int, Hashable {
    case overview
    case containers
    case stacks
    case images
    case more
}

/// Central, observable app state. Owns the configured servers, the current
/// selection, navigation shortcuts, and the live `ContainerBackend`.
@MainActor
@Observable
final class AppState {
    var servers: [Server] = []
    var selectedServerID: UUID?
    private(set) var client: (any ContainerBackend)?

    var capabilities: BackendCapabilities { client?.capabilities ?? .dockhand }

    var isDemoMode = false
    var selectedTab: AppTab = .overview
    /// Optional preset consumed by `ContainersView` when jumping from Dashboard KPIs.
    var requestedContainerFilter: String?

    /// Hawser/environment list for the active server. Loaded on connect; drives the switcher.
    var environments: [DockerEnvironment] = []
    private var demoEnvironmentID = "1"

    var selectedServer: Server? {
        servers.first { $0.id == selectedServerID }
    }

    var hasActiveConnection: Bool { client != nil }

    var selectedEnvironmentID: String {
        isDemoMode ? demoEnvironmentID : (selectedServer?.selectedEnvironmentID ?? "")
    }

    var currentEnvironment: DockerEnvironment? {
        environments.first { $0.id == selectedEnvironmentID } ?? environments.first
    }

    var currentEnvironmentName: String {
        currentEnvironment?.name ?? "Default"
    }

    var activeServerTitle: String {
        isDemoMode ? SampleData.server.name : (selectedServer?.name ?? "Longshore")
    }

    init() {
        servers = ServerStore.load()
        selectedServerID = ServerStore.loadSelectedID() ?? servers.first?.id
        rebuildClient()
    }

    // MARK: Navigation helpers

    func openContainers(filter: String? = nil) {
        requestedContainerFilter = filter
        selectedTab = .containers
    }

    // MARK: Backend factory

    static func makeBackend(
        for server: Server,
        demo: Bool = false,
        secretOverride: String? = nil,
        clientIdentityDataOverride: Data? = nil
    ) -> any ContainerBackend {
        switch server.backendKind {
        case .dockhand:
            return APIClient(server: server, demo: demo, secretOverride: secretOverride)
        case .portainer:
            return PortainerBackend(server: server, demo: demo, secretOverride: secretOverride)
        case .dockerEngine:
            return DockerEngineBackend(
                server: server,
                demo: demo,
                secretOverride: secretOverride,
                clientIdentityDataOverride: clientIdentityDataOverride
            )
        }
    }

    // MARK: Server management

    func addServer(_ server: Server, secret: String, clientIdentityData: Data? = nil) {
        var clean = server
        clean.urlString = Server.normalizedURLString(server.urlString)
        servers.append(clean)
        KeychainStore.setSecret(secret, for: clean.id)
        if clean.authMethod == .clientCertificate {
            KeychainStore.setClientIdentityData(clientIdentityData, for: clean.id)
        } else {
            KeychainStore.deleteClientIdentityData(for: clean.id)
        }
        persist()
        select(clean.id)
    }

    func updateServer(_ server: Server, secret: String?, clientIdentityData: Data? = nil) {
        guard let idx = servers.firstIndex(where: { $0.id == server.id }) else { return }
        var clean = server
        clean.urlString = Server.normalizedURLString(server.urlString)
        servers[idx] = clean
        if let secret { KeychainStore.setSecret(secret, for: clean.id) }
        if clean.authMethod == .clientCertificate {
            if let clientIdentityData {
                KeychainStore.setClientIdentityData(clientIdentityData, for: clean.id)
            }
        } else {
            KeychainStore.deleteClientIdentityData(for: clean.id)
        }
        persist()
        if selectedServerID == clean.id { rebuildClient() }
    }

    func deleteServer(_ id: UUID) {
        if let server = servers.first(where: { $0.id == id }) {
            Task.detached { try? await AppState.makeBackend(for: server).logout() }
            CookieCleaner.clear(for: server)
        }
        KeychainStore.deleteSecret(for: id)
        KeychainStore.deleteClientIdentityData(for: id)
        servers.removeAll { $0.id == id }
        if selectedServerID == id { selectedServerID = servers.first?.id }
        persist()
        rebuildClient()
    }

    func select(_ id: UUID?) {
        selectedServerID = id
        isDemoMode = false
        environments = []
        ServerStore.saveSelectedID(id)
        rebuildClient()
    }

    // MARK: Environments (Hawser hosts)

    func loadEnvironments() async {
        guard let client else { return }
        let list = (try? await client.environments()) ?? []
        environments = list
        guard !list.isEmpty else { return }
        if isDemoMode {
            if demoEnvironmentID.isEmpty || !list.map(\.id).contains(demoEnvironmentID) {
                demoEnvironmentID = list.first?.id ?? "1"
                rebuildClient()
            }
            return
        }
        guard var server = selectedServer else { return }
        let ids = list.map(\.id)
        if server.selectedEnvironmentID.isEmpty || !ids.contains(server.selectedEnvironmentID) {
            server.selectedEnvironmentID = ids.first ?? ""
            updateServer(server, secret: nil)
        }
    }

    func selectEnvironment(_ id: String) {
        Haptics.selection()
        if isDemoMode {
            guard demoEnvironmentID != id else { return }
            demoEnvironmentID = id
            rebuildClient()
            return
        }
        guard var server = selectedServer, server.selectedEnvironmentID != id else { return }
        server.selectedEnvironmentID = id
        updateServer(server, secret: nil)
    }

    func enterDemoMode() {
        isDemoMode = true
        environments = SampleData.environments
        demoEnvironmentID = SampleData.environments.first?.id ?? "1"
        rebuildClient()
    }

    func exitDemoMode() {
        isDemoMode = false
        environments = []
        rebuildClient()
    }

    // MARK: Internals

    private func rebuildClient() {
        if isDemoMode {
            var demoServer = SampleData.server
            demoServer.selectedEnvironmentID = demoEnvironmentID
            client = Self.makeBackend(for: demoServer, demo: true)
        } else if let server = selectedServer {
            client = Self.makeBackend(for: server)
        } else {
            client = nil
        }
    }

    private func persist() {
        ServerStore.save(servers)
        ServerStore.saveSelectedID(selectedServerID)
    }
}

/// Removes persisted session cookies for a given server's host from the shared
/// cookie store, using strict domain-boundary matching.
enum CookieCleaner {
    static func clear(for server: Server) {
        guard let host = server.baseURL?.host?.lowercased() else { return }
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] {
            let rawDomain = cookie.domain.lowercased()
            let domain = rawDomain.hasPrefix(".") ? String(rawDomain.dropFirst()) : rawDomain
            if host == domain || host.hasSuffix("." + domain) {
                storage.deleteCookie(cookie)
            }
        }
    }
}
