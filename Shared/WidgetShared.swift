import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Shared snapshot (no app-only dependencies)
//
// This file is compiled into BOTH the app and the widget extension. It is kept
// deliberately free of SwiftUI / app model types so the widget target stays small.
// The app converts its live models into a `DockhandSnapshot` and writes it to a
// shared App Group container; the widget reads it back.

struct DockhandSnapshot: Codable, Hashable {
    var serverName: String
    var running: Int
    var stopped: Int
    var images: Int
    var top: [SnapshotContainer]
    var updated: Date

    static let placeholder = DockhandSnapshot(
        serverName: "Homelab",
        running: 9, stopped: 3, images: 24,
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
    static let appGroup = "group.pro.dockhand.ios"
    private static let key = "dockhand.snapshot.v1"
    static let kind = "DockhandStatusWidget"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroup)
    }

    /// Called by the app after a successful dashboard refresh.
    static func write(_ snapshot: DockhandSnapshot) {
        guard let defaults, let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Called by the widget timeline provider.
    static func read() -> DockhandSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(DockhandSnapshot.self, from: data)
    }
}
