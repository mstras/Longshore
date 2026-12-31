import Foundation
import Observation

// MARK: - Persisted in-flight update operation

struct PendingUpdateOperation: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    let serverID: String
    let serverName: String
    let environmentID: String
    let environmentName: String
    let targetIDs: [String]
    let targetNames: [String]
    let isBatch: Bool
    let startedAt: Date
    let activityID: String?

    var totalCount: Int {
        max(targetIDs.count, targetNames.count, 1)
    }

    var targetTitle: String {
        if !isBatch, let name = targetNames.first, !name.isEmpty {
            return name
        }
        return totalCount == 1 ? "1 container" : "\(totalCount) containers"
    }

    func matches(serverID: String, environmentID: String) -> Bool {
        self.serverID == serverID && self.environmentID == environmentID
    }
}

// MARK: - UserDefaults persistence

enum PendingUpdateStore {
    private static let key = "longshore.pendingUpdates.v1"

    static func load() -> [PendingUpdateOperation] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let ops = try? JSONDecoder().decode([PendingUpdateOperation].self, from: data) else {
            return []
        }
        return ops
    }

    static func save(_ ops: [PendingUpdateOperation]) {
        guard let data = try? JSONEncoder().encode(ops) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func upsert(_ op: PendingUpdateOperation) {
        var list = load()
        if let idx = list.firstIndex(where: { $0.id == op.id }) {
            list[idx] = op
        } else {
            list.append(op)
        }
        save(list)
    }

    static func remove(id: UUID) {
        var list = load()
        list.removeAll { $0.id == id }
        save(list)
    }
}

// MARK: - Update outcome notification for active views

struct UpdateOutcome: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case succeeded
        case softPending
        case failed
    }

    let id: UUID
    let kind: Kind
    let serverID: String
    let environmentID: String
    let message: String
}

// MARK: - Coordinator

/// Decouples container update completion from the lifetime of the kickoff HTTP
/// POST so screen-lock, backgrounding, or socket drops never cause a false
/// "failed" state. Persists active update targets to `UserDefaults` and
/// verifies completion by polling `pending-updates` / recreated container IDs.
@MainActor
@Observable
final class UpdateCoordinator {
    static let shared = UpdateCoordinator()

    /// Soft grace window while foreground polling stays active (4 minutes).
    private static let verifyGraceSeconds: TimeInterval = 240
    /// Hard expiry after which an unresolved record is quietly cleared without
    /// marking the update as failed (15 minutes).
    private static let staleExpirySeconds: TimeInterval = 900

    var activeOperations: [PendingUpdateOperation] = PendingUpdateStore.load()
    var statusDetailByOpID: [UUID: String] = [:]
    var lastOutcome: UpdateOutcome?

    private var verifyTasks: [UUID: Task<Void, Never>] = [:]

    private init() {}

    // MARK: Queries

    func activeOperation(serverID: String, environmentID: String) -> PendingUpdateOperation? {
        activeOperations.first { $0.matches(serverID: serverID, environmentID: environmentID) }
    }

    func isUpdating(serverID: String, environmentID: String) -> Bool {
        activeOperation(serverID: serverID, environmentID: environmentID) != nil
    }

    func isUpdatingContainer(_ container: DockerContainer, serverID: String, environmentID: String) -> Bool {
        guard let op = activeOperation(serverID: serverID, environmentID: environmentID) else {
            return false
        }
        let cleanName = Self.stripSlash(container.displayName).lowercased()
        return op.targetIDs.contains(container.id)
            || op.targetNames.contains(where: { Self.stripSlash($0).lowercased() == cleanName })
    }

    func statusDetail(serverID: String, environmentID: String) -> String? {
        guard let op = activeOperation(serverID: serverID, environmentID: environmentID) else {
            return nil
        }
        return statusDetailByOpID[op.id]
    }

    // MARK: Start single / batch updates

    func startContainerUpdate(
        _ container: DockerContainer,
        client: any ContainerBackend,
        serverName: String,
        environmentName: String
    ) async {
        let serverKey = Self.serverKey(for: client)
        let envKey = client.environmentID
        guard !UserDefaults.standard.bool(forKey: AppState.readOnlyKey) else {
            lastOutcome = UpdateOutcome(
                id: UUID(),
                kind: .softPending,
                serverID: serverKey,
                environmentID: envKey,
                message: AppState.readOnlyMessage
            )
            return
        }
        guard !isUpdating(serverID: serverKey, environmentID: envKey) else { return }

        let handle = OperationActivityManager.shared.start(
            kind: .updateContainer,
            title: "Updating \(container.displayName)",
            detail: "Pulling latest image & recreating…",
            serverName: serverName,
            environmentName: environmentName
        )

        let op = PendingUpdateOperation(
            id: UUID(),
            serverID: serverKey,
            serverName: serverName,
            environmentID: envKey,
            environmentName: environmentName,
            targetIDs: [container.id],
            targetNames: [Self.stripSlash(container.displayName)],
            isBatch: false,
            startedAt: Date(),
            activityID: handle.activityID
        )

        register(op, detail: "Pulling the latest image and recreating.")
        await executeKickoff(
            op: op,
            handle: handle,
            client: client,
            kickoff: { try await client.updateContainer(id: container.id) }
        )
    }

    func startBatchUpdate(
        targets: [DockerContainer],
        client: any ContainerBackend,
        serverName: String,
        environmentName: String
    ) async {
        let serverKey = Self.serverKey(for: client)
        let envKey = client.environmentID
        guard !UserDefaults.standard.bool(forKey: AppState.readOnlyKey) else {
            lastOutcome = UpdateOutcome(
                id: UUID(),
                kind: .softPending,
                serverID: serverKey,
                environmentID: envKey,
                message: AppState.readOnlyMessage
            )
            return
        }
        guard !isUpdating(serverID: serverKey, environmentID: envKey) else { return }

        let total = max(targets.count, 1)
        let handle = OperationActivityManager.shared.start(
            kind: .updateAll,
            title: total == 1 ? "Updating 1 container" : "Updating \(total) containers",
            detail: "Pulling & recreating…",
            serverName: serverName,
            environmentName: environmentName,
            completed: total > 1 ? 0 : nil,
            total: total > 1 ? total : nil
        )

        let op = PendingUpdateOperation(
            id: UUID(),
            serverID: serverKey,
            serverName: serverName,
            environmentID: envKey,
            environmentName: environmentName,
            targetIDs: targets.map(\.id),
            targetNames: targets.map { Self.stripSlash($0.displayName) },
            isBatch: true,
            startedAt: Date(),
            activityID: handle.activityID
        )

        register(op, detail: total == 1 ? "Pulling & recreating 1 container…" : "Pulling & recreating \(total) containers…")
        await executeKickoff(
            op: op,
            handle: handle,
            client: client,
            kickoff: { try await client.updateAllContainers() }
        )
    }

    // MARK: Foreground / launch verification

    func verifyPendingOperations(activeClient: (any ContainerBackend)?, isDemo: Bool) async {
        let persisted = PendingUpdateStore.load()
        activeOperations = persisted
        guard !persisted.isEmpty else { return }

        for op in persisted {
            guard verifyTasks[op.id] == nil else { continue }
            guard let client = resolveClient(for: op, activeClient: activeClient, isDemo: isDemo) else {
                // Non-Dockhand or removed server: avoid leaving stale records forever.
                if Date().timeIntervalSince(op.startedAt) >= Self.staleExpirySeconds {
                    await expireSilently(op)
                }
                continue
            }

            let resolved = await checkOnce(op: op, client: client)
            if !resolved && activeOperations.contains(where: { $0.id == op.id }) {
                let elapsed = Date().timeIntervalSince(op.startedAt)
                if elapsed < Self.verifyGraceSeconds {
                    beginVerificationLoop(for: op, client: client)
                } else if elapsed < Self.staleExpirySeconds {
                    statusDetailByOpID[op.id] = "Still updating on server — pull to refresh."
                    await OperationActivityManager.shared.updateActivity(
                        id: op.activityID,
                        detail: "Still working — open app to refresh"
                    )
                    lastOutcome = UpdateOutcome(
                        id: UUID(),
                        kind: .softPending,
                        serverID: op.serverID,
                        environmentID: op.environmentID,
                        message: "Still updating — pull to refresh."
                    )
                } else {
                    await expireSilently(op)
                }
            }
        }
    }

    // MARK: Execution & polling internals

    private func executeKickoff(
        op: PendingUpdateOperation,
        handle: OperationActivityHandle,
        client: any ContainerBackend,
        kickoff: () async throws -> Void
    ) async {
        let total = op.totalCount
        var progressTask: Task<Void, Never>?

        if op.isBatch && total > 1 && !client.isDemo {
            progressTask = Task { [weak self] in
                var lastDone = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled, let self else { break }
                    if let pending = try? await client.pendingUpdateTargets() {
                        let remaining = Self.remainingPendingCount(for: op, in: pending)
                        let done = max(lastDone, min(total - 1, total - remaining))
                        if done > lastDone {
                            lastDone = done
                            let detail = "Updated \(done) of \(total) containers…"
                            self.statusDetailByOpID[op.id] = detail
                            await handle.update(detail: detail, completed: done, total: total)
                        }
                    }
                }
            }
        }

        do {
            try await kickoff()
            progressTask?.cancel()

            // Take the heavy SSE checkForUpdates() rescan OFF the critical path.
            // Quickly inspect pending-updates; if targets are still cached as pending,
            // kick off a detached rescan in the background.
            if let pending = try? await client.pendingUpdateTargets() {
                let remaining = Self.remainingPendingCount(for: op, in: pending)
                if remaining > 0 && !client.isDemo {
                    Task.detached { try? await client.checkForUpdates() }
                }
            }

            finishSuccess(op: op)
            let successDetail = op.isBatch
                ? (total == 1 ? "1 container updated" : "All \(total) containers updated")
                : "\(op.targetTitle) updated"
            await handle.succeed(
                detail: successDetail,
                completed: (op.isBatch && total > 1) ? total : nil,
                total: (op.isBatch && total > 1) ? total : nil
            )
        } catch {
            progressTask?.cancel()

            if error.isBackgroundInterruption {
                // Screen lock, background suspension, or transient socket drop:
                // NEVER mark as failed. On Dockhand, keep the op persisted and
                // verify real completion by polling pending-updates.
                guard client.capabilities.contains(.containerUpdates) else {
                    unregister(op.id)
                    let message = "Connection interrupted — pull to refresh to confirm."
                    await handle.update(detail: "Connection interrupted")
                    handle.detachForBackgroundVerification()
                    await OperationActivityManager.shared.endActivityImmediately(id: op.activityID)
                    lastOutcome = UpdateOutcome(
                        id: UUID(),
                        kind: .softPending,
                        serverID: op.serverID,
                        environmentID: op.environmentID,
                        message: message
                    )
                    return
                }
                let detail = "Updating on server — verifying…"
                statusDetailByOpID[op.id] = detail
                await handle.update(detail: "Updating on server…")
                handle.detachForBackgroundVerification()
                beginVerificationLoop(for: op, client: client)
                return
            }

            // Confirmed server-side rejection (e.g., HTTP 4xx/5xx).
            unregister(op.id)
            Haptics.notify(.error)
            let message = error.localizedDescription
            lastOutcome = UpdateOutcome(
                id: UUID(),
                kind: .failed,
                serverID: op.serverID,
                environmentID: op.environmentID,
                message: message
            )
            await handle.fail(detail: message)
        }
    }

    private func beginVerificationLoop(for op: PendingUpdateOperation, client: any ContainerBackend) {
        verifyTasks[op.id]?.cancel()
        verifyTasks[op.id] = Task { [weak self] in
            defer {
                if let self {
                    self.verifyTasks[op.id] = nil
                }
            }
            while !Task.isCancelled {
                guard let self, self.activeOperations.contains(where: { $0.id == op.id }) else {
                    return
                }
                let resolved = await self.checkOnce(op: op, client: client)
                if resolved { return }

                let elapsed = Date().timeIntervalSince(op.startedAt)
                if elapsed >= Self.staleExpirySeconds {
                    await self.expireSilently(op)
                    return
                }
                if elapsed >= Self.verifyGraceSeconds {
                    self.statusDetailByOpID[op.id] = "Still updating on server — pull to refresh."
                    await OperationActivityManager.shared.updateActivity(
                        id: op.activityID,
                        detail: "Still working — open app to refresh"
                    )
                    self.lastOutcome = UpdateOutcome(
                        id: UUID(),
                        kind: .softPending,
                        serverID: op.serverID,
                        environmentID: op.environmentID,
                        message: "Still updating — pull to refresh."
                    )
                    return
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    /// Returns `true` when the operation has been definitively confirmed done.
    private func checkOnce(op: PendingUpdateOperation, client: any ContainerBackend) async -> Bool {
        let total = op.totalCount
        var stalePendingCache = false
        var remaining: Int?

        do {
            if let pending = try await client.pendingUpdateTargets() {
                remaining = Self.remainingPendingCount(for: op, in: pending)
                if remaining == 0 {
                    await confirmSucceeded(op: op, triggerRescanWith: nil)
                    return true
                }
            } else {
                // Non-Dockhand backend has no pending-updates endpoint; don't spin forever.
                return false
            }
        } catch {
            // Network/suspension interruptions during polling simply retry later.
            if error.isBackgroundInterruption {
                return false
            }
            return false
        }

        // Fallback check after 15s: Dockhand's pending-updates cache may lag behind
        // actual container recreation. If every target name now has a brand-new
        // running container ID, confirm completion and trigger a detached rescan.
        if Date().timeIntervalSince(op.startedAt) > 15, !op.targetNames.isEmpty {
            if let containers = try? await client.containers(), !containers.isEmpty {
                let allRecreated = op.targetNames.enumerated().allSatisfy { idx, name in
                    let cleanName = Self.stripSlash(name).lowercased()
                    let oldID = idx < op.targetIDs.count ? op.targetIDs[idx] : nil
                    guard let current = containers.first(where: {
                        Self.stripSlash($0.displayName).lowercased() == cleanName
                    }) else {
                        return false
                    }
                    if let oldID, !oldID.isEmpty, current.id != oldID && current.state.isRunning {
                        return true
                    }
                    return false
                }
                if allRecreated {
                    stalePendingCache = true
                    await confirmSucceeded(op: op, triggerRescanWith: stalePendingCache ? client : nil)
                    return true
                }
            }
        }

        if let remaining, op.isBatch && total > 1 {
            let done = max(0, min(total - 1, total - remaining))
            let detail = done > 0
                ? "Updated \(done) of \(total) containers…"
                : "Updating on server — verifying…"
            statusDetailByOpID[op.id] = detail
            await OperationActivityManager.shared.updateActivity(
                id: op.activityID,
                detail: detail,
                completed: done,
                total: total
            )
        } else {
            statusDetailByOpID[op.id] = "Updating on server — verifying…"
            await OperationActivityManager.shared.updateActivity(
                id: op.activityID,
                detail: "Updating on server…"
            )
        }
        return false
    }

    private func confirmSucceeded(op: PendingUpdateOperation, triggerRescanWith client: (any ContainerBackend)?) async {
        let total = op.totalCount
        if let client, !client.isDemo {
            Task.detached { try? await client.checkForUpdates() }
        }
        finishSuccess(op: op)
        let successDetail = op.isBatch
            ? (total == 1 ? "1 container updated" : "All \(total) containers updated")
            : "\(op.targetTitle) updated"
        await OperationActivityManager.shared.succeedActivity(
            id: op.activityID,
            detail: successDetail,
            completed: (op.isBatch && total > 1) ? total : nil,
            total: (op.isBatch && total > 1) ? total : nil
        )
    }

    private func finishSuccess(op: PendingUpdateOperation) {
        let total = op.totalCount
        unregister(op.id)
        Haptics.notify(.success)
        let message = op.isBatch
            ? (total == 1 ? "1 container updated." : "\(total) containers updated.")
            : "\(op.targetTitle) updated."
        lastOutcome = UpdateOutcome(
            id: UUID(),
            kind: .succeeded,
            serverID: op.serverID,
            environmentID: op.environmentID,
            message: message
        )
    }

    private func expireSilently(_ op: PendingUpdateOperation) async {
        unregister(op.id)
        await OperationActivityManager.shared.endActivityImmediately(id: op.activityID)
        lastOutcome = UpdateOutcome(
            id: UUID(),
            kind: .softPending,
            serverID: op.serverID,
            environmentID: op.environmentID,
            message: "Update status timed out — pull to refresh."
        )
    }

    private func register(_ op: PendingUpdateOperation, detail: String) {
        activeOperations.removeAll { $0.id == op.id }
        activeOperations.append(op)
        statusDetailByOpID[op.id] = detail
        PendingUpdateStore.upsert(op)
    }

    private func unregister(_ id: UUID) {
        verifyTasks[id]?.cancel()
        verifyTasks[id] = nil
        activeOperations.removeAll { $0.id == id }
        statusDetailByOpID[id] = nil
        PendingUpdateStore.remove(id: id)
    }

    private func resolveClient(
        for op: PendingUpdateOperation,
        activeClient: (any ContainerBackend)?,
        isDemo: Bool
    ) -> (any ContainerBackend)? {
        if let activeClient {
            let activeKey = Self.serverKey(for: activeClient)
            if activeKey == op.serverID && activeClient.environmentID == op.environmentID {
                return activeClient
            }
            if isDemo && op.serverID == "demo" {
                return activeClient
            }
        }
        guard op.serverID != "demo", let uuid = UUID(uuidString: op.serverID) else {
            return nil
        }
        guard var server = ServerStore.load().first(where: { $0.id == uuid }),
              server.backendKind == .dockhand else {
            return nil
        }
        server.selectedEnvironmentID = op.environmentID
        return APIClient(server: server)
    }

    private static func remainingPendingCount(
        for op: PendingUpdateOperation,
        in pending: (ids: Set<String>, names: Set<String>)
    ) -> Int {
        let lowerNames = Set(pending.names.map { stripSlash($0).lowercased() })
        var remaining = 0
        for idx in 0..<op.totalCount {
            let id = idx < op.targetIDs.count ? op.targetIDs[idx] : ""
            let name = idx < op.targetNames.count ? stripSlash(op.targetNames[idx]).lowercased() : ""
            let idStillPending = !id.isEmpty && pending.ids.contains(id)
            let nameStillPending = !name.isEmpty && lowerNames.contains(name)
            if idStillPending || nameStillPending {
                remaining += 1
            }
        }
        return remaining
    }

    private static func serverKey(for client: any ContainerBackend) -> String {
        client.isDemo ? "demo" : client.server.id.uuidString
    }

    private static func stripSlash(_ s: String) -> String {
        s.hasPrefix("/") ? String(s.dropFirst()) : s
    }
}
