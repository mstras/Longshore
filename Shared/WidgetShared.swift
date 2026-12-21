import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Shared snapshot (no app-only dependencies)
//
// Compiled into BOTH the app and the widget extension. Backward-compatible
// defaults allow older cached snapshots to decode cleanly after upgrades.

struct LongshoreSnapshot: Codable, Hashable {
    var serverName: String
    var environmentName: String?
    var running: Int
    var stopped: Int
    var images: Int
    var updatesAvailable: Int?
    var cpuFraction: Double?
    var memFraction: Double?
    var top: [SnapshotContainer]
    var updated: Date

    static let placeholder = LongshoreSnapshot(
        serverName: "homeserv",
        environmentName: "Local",
        running: 9,
        stopped: 3,
        images: 24,
        updatesAvailable: 2,
        cpuFraction: 0.18,
        memFraction: 0.39,
        top: [
            .init(name: "ocis", running: true),
            .init(name: "traefik", running: true),
            .init(name: "postgres", running: true),
            .init(name: "grafana", running: false)
        ],
        updated: Date()
    )
}

struct SnapshotContainer: Codable, Hashable, Identifiable {
    var id: String { name }
    var name: String
    var running: Bool
}

// MARK: - App Group bridge

enum WidgetBridge {
    /// Must match the App Group capability enabled on BOTH targets.
    static let appGroup = "group.pro.longshore.ios"
    private static let key = "longshore.snapshot.v1"
    static let kind = "LongshoreStatusWidget"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroup)
    }

    /// Called by the app after a successful dashboard refresh.
    static func write(_ snapshot: LongshoreSnapshot) {
        guard let defaults, let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Called by the widget timeline provider.
    static func read() -> LongshoreSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LongshoreSnapshot.self, from: data)
    }
}
