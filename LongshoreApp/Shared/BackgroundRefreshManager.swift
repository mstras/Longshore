import Foundation
import BackgroundTasks

// MARK: - Notification preferences

enum NotificationSettings {
    static let enabledKey = "longshore.notifications.enabled"
    static let alertHealthKey = "longshore.notifications.health"
    static let alertUpdatesKey = "longshore.notifications.updates"
    static let lastCheckDateKey = "longshore.bg.lastCheckDate"
    static let lastCheckSummaryKey = "longshore.bg.lastCheckSummary"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    static var alertHealth: Bool {
        UserDefaults.standard.object(forKey: alertHealthKey) as? Bool ?? true
    }

    static var alertUpdates: Bool {
        UserDefaults.standard.object(forKey: alertUpdatesKey) as? Bool ?? true
    }
}

// MARK: - Stored fleet snapshot for transition diffing

struct StoredEnvHealth: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var online: Bool
    var running: Int
    var stopped: Int
    var unhealthy: Int
    var restarting: Int
    var pendingUpdates: Int
}

struct BackgroundCheckResult: Sendable {
    let environmentsChecked: Int
    let alertsSent: Int
    let isBaseline: Bool
    let summary: String
}

// MARK: - Background Refresh Manager

/// Schedules opportunistic `BGAppRefreshTask` checks against the active
/// Dockhand server using a single `allDashboardStats()` call, diffs against
/// stored per-environment state, and fires de-duped local notifications only
/// for new problem transitions.
final class BackgroundRefreshManager: @unchecked Sendable {
    static let shared = BackgroundRefreshManager()

    /// Must match `BGTaskSchedulerPermittedIdentifiers` in `Info.plist` verbatim.
    static let taskIdentifier = "pro.longshore.refresh"
    private static let snapshotKeyPrefix = "longshore.bg.fleetState.v1."

    private init() {}

    func resolveDockhandServer() -> Server? {
        let servers = ServerStore.load()
        guard !servers.isEmpty else { return nil }
        let selectedID = ServerStore.loadSelectedID()
        let selected = selectedID.flatMap { id in servers.first(where: { $0.id == id }) } ?? servers.first
        guard let server = selected, server.backendKind == .dockhand else {
            return nil
        }
        return server
    }

    func scheduleIfEnabled() {
        guard NotificationSettings.isEnabled, resolveDockhandServer() != nil else {
            cancelPending()
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func cancelPending() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
    }

    /// Invoked by SwiftUI's `.backgroundTask(.appRefresh(...))` handler.
    /// Always reschedules the next opportunistic run before returning.
    func handleBackgroundRefresh() async {
        defer { scheduleIfEnabled() }
        guard NotificationSettings.isEnabled, !Task.isCancelled else { return }
        _ = await runHealthCheck(demoMode: false, clientOverride: nil)
    }

    func runHealthCheck(
        demoMode: Bool = false,
        clientOverride: (any ContainerBackend)? = nil
    ) async -> BackgroundCheckResult {
        let client: any ContainerBackend
        let storageID: String

        if let clientOverride {
            if !demoMode && clientOverride.server.backendKind != .dockhand {
                let summary = "Skipped (Dockhand server required)"
                recordCheck(summary: summary)
                return BackgroundCheckResult(
                    environmentsChecked: 0,
                    alertsSent: 0,
                    isBaseline: false,
                    summary: summary
                )
            }
            client = clientOverride
            storageID = demoMode ? "demo" : clientOverride.server.id.uuidString
        } else {
            guard let server = resolveDockhandServer() else {
                let summary = "Skipped (no Dockhand server configured)"
                recordCheck(summary: summary)
                return BackgroundCheckResult(
                    environmentsChecked: 0,
                    alertsSent: 0,
                    isBaseline: false,
                    summary: summary
                )
            }
            client = APIClient(server: server)
            storageID = server.id.uuidString
        }

        do {
            let entries = try await client.allDashboardStats()
            guard !Task.isCancelled else {
                return BackgroundCheckResult(
                    environmentsChecked: 0,
                    alertsSent: 0,
                    isBaseline: false,
                    summary: "Check cancelled"
                )
            }

            let previous = loadSnapshot(for: storageID)
            let updatedSnapshot = Dictionary(
                uniqueKeysWithValues: entries.compactMap { entry -> (String, StoredEnvHealth)? in
                    guard !entry.id.isEmpty else { return nil }
                    let label = entry.name.isEmpty ? "Environment \(entry.id)" : entry.name
                    return (
                        entry.id,
                        StoredEnvHealth(
                            id: entry.id,
                            name: label,
                            online: entry.online,
                            running: entry.containers.running,
                            stopped: entry.containers.stopped,
                            unhealthy: entry.containers.unhealthy,
                            restarting: entry.containers.restarting,
                            pendingUpdates: entry.containers.pendingUpdates
                        )
                    )
                }
            )
            saveSnapshot(updatedSnapshot, for: storageID)

            guard let previous else {
                let summary = "Baseline saved (\(entries.count) env\(entries.count == 1 ? "" : "s"))"
                recordCheck(summary: summary)
                return BackgroundCheckResult(
                    environmentsChecked: entries.count,
                    alertsSent: 0,
                    isBaseline: true,
                    summary: summary
                )
            }

            let alerts = Self.computeAlerts(
                previous: previous,
                current: entries,
                alertHealth: NotificationSettings.alertHealth,
                alertUpdates: NotificationSettings.alertUpdates
            )
            await NotificationManager.shared.deliverAll(alerts)

            let summary = alerts.isEmpty
                ? "Checked \(entries.count) env\(entries.count == 1 ? "" : "s") · no new issues"
                : "Checked \(entries.count) env\(entries.count == 1 ? "" : "s") · \(alerts.count) alert\(alerts.count == 1 ? "" : "s") sent"
            recordCheck(summary: summary)
            return BackgroundCheckResult(
                environmentsChecked: entries.count,
                alertsSent: alerts.count,
                isBaseline: false,
                summary: summary
            )
        } catch {
            // Do not overwrite the stored baseline snapshot on transient failures.
            let summary = "Check failed: \(error.localizedDescription)"
            recordCheck(summary: summary)
            return BackgroundCheckResult(
                environmentsChecked: 0,
                alertsSent: 0,
                isBaseline: false,
                summary: summary
            )
        }
    }

    static func computeAlerts(
        previous: [String: StoredEnvHealth],
        current: [DashboardEnvironmentStats],
        alertHealth: Bool,
        alertUpdates: Bool
    ) -> [FleetAlert] {
        var alerts: [FleetAlert] = []
        for env in current where !env.id.isEmpty {
            let prev = previous[env.id]
            let envName = env.name.isEmpty ? "Environment \(env.id)" : env.name

            if alertHealth && !env.online && (prev?.online ?? true) {
                alerts.append(
                    FleetAlert(
                        id: "longshore.offline.\(env.id).\(Int(Date().timeIntervalSince1970))",
                        kind: .environmentOffline,
                        title: "\(envName) is offline",
                        body: "Longshore could not reach this environment during its background check.",
                        threadIdentifier: "longshore.env.\(env.id)"
                    )
                )
            }

            if alertHealth && env.online && env.containers.unhealthy > 0 && env.containers.unhealthy > (prev?.unhealthy ?? 0) {
                let count = env.containers.unhealthy
                alerts.append(
                    FleetAlert(
                        id: "longshore.unhealthy.\(env.id).\(count).\(Int(Date().timeIntervalSince1970))",
                        kind: .containerUnhealthy,
                        title: "\(envName): \(count) unhealthy container\(count == 1 ? "" : "s")",
                        body: "One or more containers reported an unhealthy status.",
                        threadIdentifier: "longshore.env.\(env.id)"
                    )
                )
            }

            if alertUpdates && env.online && env.containers.pendingUpdates > 0 && env.containers.pendingUpdates > (prev?.pendingUpdates ?? 0) {
                let count = env.containers.pendingUpdates
                alerts.append(
                    FleetAlert(
                        id: "longshore.updates.\(env.id).\(count).\(Int(Date().timeIntervalSince1970))",
                        kind: .updatesAvailable,
                        title: "\(envName): \(count) update\(count == 1 ? "" : "s") available",
                        body: "New container images are ready to pull.",
                        threadIdentifier: "longshore.env.\(env.id)"
                    )
                )
            }
        }
        return alerts
    }

    func clearStoredState(for storageID: String) {
        UserDefaults.standard.removeObject(forKey: Self.snapshotKeyPrefix + storageID)
    }

    private func loadSnapshot(for storageID: String) -> [String: StoredEnvHealth]? {
        guard let data = UserDefaults.standard.data(forKey: Self.snapshotKeyPrefix + storageID) else {
            return nil
        }
        return try? JSONDecoder().decode([String: StoredEnvHealth].self, from: data)
    }

    private func saveSnapshot(_ snapshot: [String: StoredEnvHealth], for storageID: String) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: Self.snapshotKeyPrefix + storageID)
    }

    private func recordCheck(summary: String) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: NotificationSettings.lastCheckDateKey)
        UserDefaults.standard.set(summary, forKey: NotificationSettings.lastCheckSummaryKey)
    }
}
