import Foundation
import UserNotifications

// MARK: - Alert types

enum FleetAlertKind: String, Sendable {
    case environmentOffline
    case containerUnhealthy
    case updatesAvailable
    case test
}

struct FleetAlert: Hashable, Sendable {
    let id: String
    let kind: FleetAlertKind
    let title: String
    let body: String
    let threadIdentifier: String
}

// MARK: - Local Notification Manager

/// Manages opt-in local notifications for background fleet health checks.
/// Authorization is NEVER requested at launch — only when the user enables
/// alerts in Settings.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationManager()

    private override init() {
        super.init()
    }

    /// Allows local notifications to display as banners even when Longshore is
    /// foregrounded (e.g. while testing "Run Check Now" in Settings). Does not
    /// trigger any permission prompt.
    func installForegroundDelegate() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        installForegroundDelegate()
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func deliver(_ alert: FleetAlert) async {
        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = alert.threadIdentifier
        content.interruptionLevel = .active

        let request = UNNotificationRequest(
            identifier: alert.id,
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    func deliverAll(_ alerts: [FleetAlert]) async {
        for alert in alerts {
            await deliver(alert)
        }
    }

    func sendTestNotification() async -> Bool {
        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            return false
        }
        let alert = FleetAlert(
            id: "longshore.test.\(UUID().uuidString)",
            kind: .test,
            title: "Longshore Alerts Active",
            body: "Background fleet notifications are working.",
            threadIdentifier: "longshore.test"
        )
        await deliver(alert)
        return true
    }
}
