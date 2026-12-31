import Foundation
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - Live Activity Handle

@MainActor
final class OperationActivityHandle {
    #if canImport(ActivityKit)
    private let activity: Activity<OperationActivityAttributes>?
    #endif
    private var backgroundTaskID: UIBackgroundTaskIdentifier
    private var isEnded = false
    private var lastCompleted: Int?
    private var lastTotal: Int?

    var activityID: String? {
        #if canImport(ActivityKit)
        return activity?.id
        #else
        return nil
        #endif
    }

    #if canImport(ActivityKit)
    init(
        activity: Activity<OperationActivityAttributes>?,
        backgroundTaskID: UIBackgroundTaskIdentifier,
        initialCompleted: Int?,
        initialTotal: Int?
    ) {
        self.activity = activity
        self.backgroundTaskID = backgroundTaskID
        self.lastCompleted = initialCompleted
        self.lastTotal = initialTotal
    }
    #else
    init(
        backgroundTaskID: UIBackgroundTaskIdentifier,
        initialCompleted: Int?,
        initialTotal: Int?
    ) {
        self.backgroundTaskID = backgroundTaskID
        self.lastCompleted = initialCompleted
        self.lastTotal = initialTotal
    }
    #endif

    func update(detail: String, completed: Int? = nil, total: Int? = nil) async {
        guard !isEnded else { return }
        if let completed { lastCompleted = completed }
        if let total { lastTotal = total }
        #if canImport(ActivityKit)
        guard let activity else { return }
        let state = OperationActivityAttributes.ContentState(
            phase: .running,
            detail: Self.sanitize(detail),
            completed: lastCompleted,
            total: lastTotal,
            finishedAt: nil
        )
        let content = ActivityContent(
            state: state,
            staleDate: Date().addingTimeInterval(600)
        )
        await activity.update(content)
        #endif
    }

    func succeed(
        detail: String,
        completed: Int? = nil,
        total: Int? = nil,
        dismissAfter: TimeInterval = 45
    ) async {
        guard !isEnded else { return }
        isEnded = true
        let finalCompleted = completed ?? lastCompleted
        let finalTotal = total ?? lastTotal
        #if canImport(ActivityKit)
        if let activity {
            let state = OperationActivityAttributes.ContentState(
                phase: .succeeded,
                detail: Self.sanitize(detail),
                completed: finalCompleted,
                total: finalTotal,
                finishedAt: Date()
            )
            let content = ActivityContent(state: state, staleDate: nil)
            await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(dismissAfter)))
        }
        #endif
        endBackgroundTask()
    }

    func fail(detail: String, dismissAfter: TimeInterval = 60) async {
        guard !isEnded else { return }
        isEnded = true
        #if canImport(ActivityKit)
        if let activity {
            let state = OperationActivityAttributes.ContentState(
                phase: .failed,
                detail: Self.sanitize(detail),
                completed: nil,
                total: nil,
                finishedAt: Date()
            )
            let content = ActivityContent(state: state, staleDate: nil)
            await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(dismissAfter)))
        }
        #endif
        endBackgroundTask()
    }

    /// Releases the ~30s UIKit background task without ending the Live Activity,
    /// so verification on foreground/reopen can update or finish it by ID.
    func detachForBackgroundVerification() {
        isEnded = true
        endBackgroundTask()
    }

    /// Synchronous cleanup safe to invoke from a `defer` block.
    func cancelIfUnfinished() {
        guard !isEnded else { return }
        isEnded = true
        endBackgroundTask()
        #if canImport(ActivityKit)
        guard let activity else { return }
        Task { @MainActor in
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    fileprivate static func sanitize(_ text: String, maxLength: Int = 120) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }
}

// MARK: - Live Activity Manager

@MainActor
final class OperationActivityManager {
    static let shared = OperationActivityManager()

    private init() {}

    func start(
        kind: OperationKind,
        title: String,
        detail: String,
        serverName: String,
        environmentName: String,
        completed: Int? = nil,
        total: Int? = nil
    ) -> OperationActivityHandle {
        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
        bgTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "pro.longshore.op.\(kind.rawValue)"
        ) {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }

        #if canImport(ActivityKit)
        var createdActivity: Activity<OperationActivityAttributes>?
        if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = OperationActivityAttributes(
                kind: kind,
                title: OperationActivityHandle.sanitize(title, maxLength: 60),
                serverName: OperationActivityHandle.sanitize(serverName, maxLength: 40),
                environmentName: OperationActivityHandle.sanitize(environmentName, maxLength: 40),
                startedAt: Date()
            )
            let initialState = OperationActivityAttributes.ContentState(
                phase: .running,
                detail: OperationActivityHandle.sanitize(detail),
                completed: completed,
                total: total,
                finishedAt: nil
            )
            let content = ActivityContent(
                state: initialState,
                staleDate: Date().addingTimeInterval(600)
            )
            createdActivity = try? Activity<OperationActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            let newID = createdActivity?.id
            Task { @MainActor in
                await self.dismissFinishedActivities(excludingID: newID)
            }
        }
        return OperationActivityHandle(
            activity: createdActivity,
            backgroundTaskID: bgTaskID,
            initialCompleted: completed,
            initialTotal: total
        )
        #else
        return OperationActivityHandle(
            backgroundTaskID: bgTaskID,
            initialCompleted: completed,
            initialTotal: total
        )
        #endif
    }

    func updateActivity(
        id: String?,
        detail: String,
        completed: Int? = nil,
        total: Int? = nil
    ) async {
        #if canImport(ActivityKit)
        guard let id,
              let activity = Activity<OperationActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let state = OperationActivityAttributes.ContentState(
            phase: .running,
            detail: OperationActivityHandle.sanitize(detail),
            completed: completed ?? activity.content.state.completed,
            total: total ?? activity.content.state.total,
            finishedAt: nil
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
        await activity.update(content)
        #endif
    }

    func succeedActivity(
        id: String?,
        detail: String,
        completed: Int? = nil,
        total: Int? = nil,
        dismissAfter: TimeInterval = 45
    ) async {
        #if canImport(ActivityKit)
        guard let id,
              let activity = Activity<OperationActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let state = OperationActivityAttributes.ContentState(
            phase: .succeeded,
            detail: OperationActivityHandle.sanitize(detail),
            completed: completed ?? activity.content.state.completed,
            total: total ?? activity.content.state.total,
            finishedAt: Date()
        )
        let content = ActivityContent(state: state, staleDate: nil)
        await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(dismissAfter)))
        #endif
    }

    func failActivity(id: String?, detail: String, dismissAfter: TimeInterval = 60) async {
        #if canImport(ActivityKit)
        guard let id,
              let activity = Activity<OperationActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let state = OperationActivityAttributes.ContentState(
            phase: .failed,
            detail: OperationActivityHandle.sanitize(detail),
            completed: nil,
            total: nil,
            finishedAt: Date()
        )
        let content = ActivityContent(state: state, staleDate: nil)
        await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(dismissAfter)))
        #endif
    }

    func endActivityImmediately(id: String?) async {
        #if canImport(ActivityKit)
        guard let id,
              let activity = Activity<OperationActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        await activity.end(nil, dismissalPolicy: .immediate)
        #endif
    }

    /// Called on cold app launch: ends orphaned `.running` activities cleanly,
    /// while sparing any activity linked to a persisted in-flight update still
    /// inside its verification window so `UpdateCoordinator` can confirm it.
    func endStaleActivities() async {
        #if canImport(ActivityKit)
        let now = Date()
        let protectedIDs: Set<String> = Set(
            PendingUpdateStore.load()
                .filter { now.timeIntervalSince($0.startedAt) < 900 }
                .compactMap(\.activityID)
        )
        for activity in Activity<OperationActivityAttributes>.activities {
            guard !protectedIDs.contains(activity.id) else { continue }
            if activity.content.state.phase == .running {
                let state = OperationActivityAttributes.ContentState(
                    phase: .failed,
                    detail: "Operation interrupted",
                    completed: nil,
                    total: nil,
                    finishedAt: Date()
                )
                let content = ActivityContent(state: state, staleDate: nil)
                await activity.end(content, dismissalPolicy: .immediate)
            }
        }
        #endif
    }

    #if canImport(ActivityKit)
    private func dismissFinishedActivities(excludingID: String?) async {
        for activity in Activity<OperationActivityAttributes>.activities {
            guard activity.id != excludingID else { continue }
            if activity.content.state.phase != .running {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
    #endif
}
