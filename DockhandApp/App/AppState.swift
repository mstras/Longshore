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

    var selectedServer: Server? {
        servers.first { $0.id == selectedServerID }
    }

    var hasActiveConnection: Bool { client != nil }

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
        KeychainStore.deleteSecret(for: id)
        servers.removeAll { $0.id == id }
        if selectedServerID == id { selectedServerID = servers.first?.id }
        persist()
        rebuildClient()
    }

    func select(_ id: UUID?) {
        selectedServerID = id
        isDemoMode = false
        ServerStore.saveSelectedID(id)
        rebuildClient()
    }

    func enterDemoMode() {
        isDemoMode = true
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
