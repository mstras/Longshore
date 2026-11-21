import Foundation

/// Persists the list of configured servers (metadata only) in UserDefaults.
/// Secrets are handled separately by `KeychainStore`.
struct ServerStore {
    private static let key = "longshore.servers.v1"
    private static let selectedKey = "longshore.selectedServer.v1"

    static func load() -> [Server] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let servers = try? JSONDecoder().decode([Server].self, from: data)
        else { return [] }
        return servers
    }

    static func save(_ servers: [Server]) {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func loadSelectedID() -> UUID? {
        guard let s = UserDefaults.standard.string(forKey: selectedKey) else { return nil }
        return UUID(uuidString: s)
    }

    static func saveSelectedID(_ id: UUID?) {
        UserDefaults.standard.set(id?.uuidString, forKey: selectedKey)
    }
}
