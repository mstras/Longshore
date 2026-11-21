import SwiftUI
import Observation

/// Central, observable app state. Owns the configured servers, the current
/// selection, and the live `APIClient` for the selected server.
@MainActor
@Observable
final class AppState {
    var servers: [Server] = []
    var selectedServerID: UUID?
    private(set) var client: APIClient?

    var isDemoMode = false

    /// Hawser/environment list for the active server (one Dockhand instance can
    /// front several Docker hosts). Loaded on connect; drives the switcher.
    var environments: [DockerEnvironment] = []
    private var demoEnvironmentID = ""

    var selectedServer: Server? {
        servers.first { $0.id == selectedServerID }
    }

    var hasActiveConnection: Bool { client != nil }

    /// Currently selected environment id (per-server for real servers; a local
    /// value in demo mode so the switcher still reflects the choice).
    var selectedEnvironmentID: String {
        isDemoMode ? demoEnvironmentID : (selectedServer?.selectedEnvironmentID ?? "")
    }

    var currentEnvironmentName: String {
        environments.first { $0.id == selectedEnvironmentID }?.name
            ?? environments.first?.name
            ?? "Default"
    }

    init() {
        servers = ServerStore.load()
        selectedServerID = ServerStore.loadSelectedID() ?? servers.first?.id
        rebuildClient()
    }

    // MARK: Server management

    func addServer(_ server: Server, secret: String) {
        servers.append(server)
        KeychainStore.setSecret(secret, for: server.id)
        persist()
        select(server.id)
    }

    func updateServer(_ server: Server, secret: String?) {
        guard let idx = servers.firstIndex(where: { $0.id == server.id }) else { return }
        servers[idx] = server
        if let secret { KeychainStore.setSecret(secret, for: server.id) }
        persist()
        if selectedServerID == server.id { rebuildClient() }
    }

    func deleteServer(_ id: UUID) {
        if let server = servers.first(where: { $0.id == id }) {
            // Best-effort server-side logout (invalidates the remote session), then
            // remove the local session cookie so no credential lingers on-device.
            Task.detached { try? await APIClient(server: server).logout() }
            CookieCleaner.clear(for: server)
        }
        KeychainStore.deleteSecret(for: id)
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

    /// Loads the environment list for the active server and ensures a valid
    /// environment is selected — defaulting to the first when none is set yet,
    /// or when the saved one no longer exists on the server.
    func loadEnvironments() async {
        guard let client else { return }
        let list = (try? await client.environments()) ?? []
        environments = list
        guard !list.isEmpty else { return }
        if isDemoMode {
            if demoEnvironmentID.isEmpty { demoEnvironmentID = list.first?.id ?? "" }
            return
        }
        guard var server = selectedServer else { return }
        let ids = list.map(\.id)
        if server.selectedEnvironmentID.isEmpty || !ids.contains(server.selectedEnvironmentID) {
            server.selectedEnvironmentID = ids.first ?? ""
            updateServer(server, secret: nil)
        }
    }

    /// Switches the active Docker host. For real servers this persists the choice
    /// and rebuilds the client; the tab view keys its identity on the environment,
    /// so every tab reloads against the newly selected host.
    func selectEnvironment(_ id: String) {
        if isDemoMode { demoEnvironmentID = id; return }
        guard var server = selectedServer, server.selectedEnvironmentID != id else { return }
        server.selectedEnvironmentID = id
        updateServer(server, secret: nil)
    }

    func enterDemoMode() {
        isDemoMode = true
        environments = []
        demoEnvironmentID = ""
        client = APIClient(server: SampleData.server, demo: true)
    }

    // MARK: Internals

    private func rebuildClient() {
        if isDemoMode {
            client = APIClient(server: SampleData.server, demo: true)
        } else if let server = selectedServer {
            client = APIClient(server: server)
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
/// cookie store, so deleting a server doesn't leave an active session behind.
enum CookieCleaner {
    static func clear(for server: Server) {
        guard let host = server.baseURL?.host else { return }
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] {
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            if host == domain || host.hasSuffix(domain) || domain.hasSuffix(host) {
                storage.deleteCookie(cookie)
            }
        }
    }
}
