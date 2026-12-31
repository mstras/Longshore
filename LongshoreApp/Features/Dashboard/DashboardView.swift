import SwiftUI

@MainActor
@Observable
final class DashboardModel {
    var dashboardStats: DashboardEnvironmentStats?
    var hostCPUCount: Int?
    var info: SystemInfo?
    var containers: [DockerContainer] = []
    var images: [DockerImage] = []
    var stacks: [ComposeStack] = []
    var usage: HostUsage?

    var containerStats: [ContainerStats] = []
    var containerStatsByID: [String: ContainerStats] = [:]
    var containerStatsByName: [String: ContainerStats] = [:]
    var ioRatesByID: [String: ContainerIORates] = [:]

    var cpuHistory: [Double] = []
    var memHistory: [Double] = []

    var isLoading = false
    var isMeasuringHost = false
    var isPolling = false
    var errorMessage: String?

    private var lastStatsTimestamp: Date?
    private var pollTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var seedTask: Task<Void, Never>?
    private var loadedKey: String?
    private var activePollKey: String?

    func load(
        _ client: any ContainerBackend,
        key: String,
        onUpdate: (@MainActor () -> Void)? = nil
    ) async {
        errorMessage = nil

        if loadedKey != key {
            pollTask?.cancel()
            pollTask = nil
            streamTask?.cancel()
            streamTask = nil
            seedTask?.cancel()
            seedTask = nil
            resetLiveSeries()
            loadedKey = key
        }

        if client.supportsDashboardStatsStream {
            // Dockhand SSE path: paint container counts & Top 5 immediately while
            // the SSE stream resolves host CPU/mem without blocking on all 9 hosts.
            streamTask?.cancel()
            streamTask = nil
            seedTask?.cancel()
            seedTask = nil
            self.info = nil
            isLoading = containers.isEmpty
            isMeasuringHost = (usage == nil)

            streamTask = Task { [weak self] in
                await self?.consumeDashboardStream(
                    client,
                    stopAfterCurrentEnvMetrics: false,
                    onUpdate: onUpdate
                )
            }

            // Seed full counts concurrently from the aggregate endpoint (no
            // `loading` flags, all keys present) without blocking initial paint.
            seedTask = Task { [weak self] in
                guard let seed = try? await client.dashboardStats(),
                      !Task.isCancelled,
                      let self,
                      self.loadedKey == key else { return }
                self.applyDashboardStats(seed)
                onUpdate?()
            }

            let cachedCPU = hostCPUCount
            async let contsTask = client.containers()
            async let allStatsTask = client.containerStatsAll()
            async let cpuCountTask: Int? = (cachedCPU == nil) ? (try? await client.hostCPUCount()) : cachedCPU
            do {
                self.containers = try await contsTask
            } catch {
                self.errorMessage = error.localizedDescription
            }
            let allStats = (try? await allStatsTask) ?? []
            applyContainerStats(allStats)
            if let cpus = await cpuCountTask, cpus > 0 {
                self.hostCPUCount = cpus
            }
            isLoading = false
            return
        }

        // Portainer / Docker Engine fallback path.
        isLoading = true
        self.dashboardStats = nil
        async let contsTask = client.containers()
        async let infoResult = client.systemInfo()
        async let stacksResult = client.stacks()
        async let imagesResult = client.images()
        do {
            let conts = try await contsTask
            self.containers = conts
            self.info = try? await infoResult
            self.stacks = (try? await stacksResult) ?? []
            self.images = (try? await imagesResult) ?? []
            let runningIDs = conts.filter { $0.state.isRunning }.map(\.id)
            if let host = try? await client.hostUsage(running: runningIDs) {
                applyFallbackUsage(host)
            }
        } catch {
            errorMessage = error.localizedDescription
            _ = try? await infoResult
            _ = try? await stacksResult
            _ = try? await imagesResult
        }
        isLoading = false
    }

    func startPolling(
        _ client: any ContainerBackend,
        key: String,
        intervalSeconds: Double = 3.0,
        onUpdate: (@MainActor () -> Void)? = nil
    ) {
        pollTask?.cancel()
        pollTask = nil
        if activePollKey != key {
            if loadedKey != key {
                streamTask?.cancel()
                streamTask = nil
            }
            activePollKey = key
        }
        isPolling = true
        let sleepSeconds = max(2.0, intervalSeconds)

        pollTask = Task { [weak self] in
            if let initialStream = self?.streamTask {
                await initialStream.value
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(sleepSeconds))
                guard !Task.isCancelled, let self else { break }

                if client.supportsDashboardStatsStream {
                    let needsCPUCount = (self.hostCPUCount == nil)
                    async let allStatsTask = client.containerStatsAll()
                    async let cpuCountTask: Int? = needsCPUCount ? (try? await client.hostCPUCount()) : nil
                    await self.consumeDashboardStream(
                        client,
                        stopAfterCurrentEnvMetrics: true,
                        onUpdate: onUpdate
                    )
                    let allStats = (try? await allStatsTask) ?? []
                    let fetchedCPUs = await cpuCountTask
                    guard !Task.isCancelled else { break }
                    if let cpus = fetchedCPUs, cpus > 0 {
                        self.hostCPUCount = cpus
                    }
                    self.applyContainerStats(allStats)
                    onUpdate?()
                } else if self.dashboardStats == nil && self.containers.count <= 12 {
                    let runningIDs = self.containers.filter { $0.state.isRunning }.map(\.id)
                    if let host = try? await client.hostUsage(running: runningIDs), !Task.isCancelled {
                        self.applyFallbackUsage(host)
                        onUpdate?()
                    }
                }
            }
            self?.isPolling = false
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil
        seedTask?.cancel()
        seedTask = nil
        isPolling = false
        isMeasuringHost = false
    }

    private func resetLiveSeries() {
        dashboardStats = nil
        hostCPUCount = nil
        usage = nil
        isMeasuringHost = false
        containerStats = []
        containerStatsByID = [:]
        containerStatsByName = [:]
        ioRatesByID = [:]
        cpuHistory = []
        memHistory = []
        lastStatsTimestamp = nil
    }

    private func consumeDashboardStream(
        _ client: any ContainerBackend,
        stopAfterCurrentEnvMetrics: Bool,
        onUpdate: (@MainActor () -> Void)?
    ) async {
        let targetID = client.environmentID
        var receivedTarget = false
        var receivedMetrics = false
        var receivedCounts = false

        if let stream = client.dashboardStatsStream() {
            do {
                for try await entry in stream {
                    guard !Task.isCancelled else { return }
                    let matches = entry.id == targetID || (targetID.isEmpty && !receivedTarget)
                    if matches {
                        receivedTarget = true
                        if entry.hasMetrics || !entry.online {
                            receivedMetrics = true
                        }
                        if entry.isCountsResolved || !entry.online {
                            receivedCounts = true
                        }
                        applyDashboardStats(entry)
                        onUpdate?()
                        if stopAfterCurrentEnvMetrics && receivedMetrics {
                            break
                        }
                    }
                }
            } catch {
                if Task.isCancelled { return }
                let needsFallback = !receivedMetrics || (!stopAfterCurrentEnvMetrics && !receivedCounts)
                if needsFallback, let dash = try? await client.dashboardStats(), !Task.isCancelled {
                    applyDashboardStats(dash)
                    onUpdate?()
                    receivedMetrics = true
                    if dash.isCountsResolved || !dash.online {
                        receivedCounts = true
                    }
                }
            }
        }

        let needsPostStreamFallback = !receivedMetrics || (!stopAfterCurrentEnvMetrics && !receivedCounts)
        if !Task.isCancelled && needsPostStreamFallback {
            if let dash = try? await client.dashboardStats(), !Task.isCancelled {
                applyDashboardStats(dash)
                onUpdate?()
            }
        }

        if !Task.isCancelled {
            isMeasuringHost = false
        }
    }

    private func applyContainerStats(_ allStats: [ContainerStats]) {
        let now = Date()
        if let prevTime = lastStatsTimestamp {
            let elapsed = now.timeIntervalSince(prevTime)
            if elapsed > 0.2 {
                var rates: [String: ContainerIORates] = [:]
                for stat in allStats where !stat.containerID.isEmpty {
                    if let prev = containerStatsByID[stat.containerID] {
                        rates[stat.containerID] = ContainerIORates.diff(from: prev, to: stat, elapsed: elapsed)
                    }
                }
                ioRatesByID = rates
            }
        }

        var perCPU: [String: Double] = [:]
        var byID: [String: ContainerStats] = [:]
        var byName: [String: ContainerStats] = [:]
        for stat in allStats {
            if !stat.containerID.isEmpty {
                perCPU[stat.containerID] = stat.cpuPercent
                byID[stat.containerID] = stat
            }
            if let name = stat.name, !name.isEmpty {
                let normalized = Self.stripSlash(name).lowercased()
                byName[normalized] = stat
            }
        }

        self.containerStats = allStats
        self.containerStatsByID = byID
        self.containerStatsByName = byName
        self.lastStatsTimestamp = now

        if var current = self.usage {
            current.perContainerCPU = perCPU
            current.perContainerStats = byID
            self.usage = current
        }
    }

    private func applyDashboardStats(_ dash: DashboardEnvironmentStats) {
        if let existing = self.dashboardStats {
            self.dashboardStats = existing.merged(with: dash)
        } else {
            self.dashboardStats = dash
        }
        if dash.hasMetrics {
            let host = HostUsage(
                cpuPercent: dash.metrics.cpuPercent,
                memPercent: dash.metrics.memoryPercent,
                memUsedBytes: dash.metrics.memoryUsed,
                memTotalBytes: dash.metrics.memoryTotal,
                perContainerCPU: usage?.perContainerCPU ?? [:],
                perContainerStats: containerStatsByID
            )
            self.usage = host
            appendHistory(cpu: host.cpuFraction, mem: host.memFraction)
            self.isMeasuringHost = false
        } else if !dash.online {
            self.isMeasuringHost = false
        }
    }

    private func applyFallbackUsage(_ host: HostUsage) {
        self.usage = host
        if !host.perContainerStats.isEmpty {
            let list = Array(host.perContainerStats.values)
            self.containerStats = list
            self.containerStatsByID = host.perContainerStats
        }
        appendHistory(cpu: host.cpuFraction, mem: host.memFraction)
    }

    private func appendHistory(cpu: Double, mem: Double) {
        cpuHistory.append(min(1, max(0, cpu)))
        memHistory.append(min(1, max(0, mem)))
        if cpuHistory.count > 24 { cpuHistory.removeFirst() }
        if memHistory.count > 24 { memHistory.removeFirst() }
    }

    private static func stripSlash(_ value: String) -> String {
        value.hasPrefix("/") ? String(value.dropFirst()) : value
    }

    // MARK: Derived counts (prefer /api/dashboard/stats on Dockhand)

    var runningCount: Int {
        if let dash = dashboardStats, dash.containers.total > 0 {
            return dash.containers.running
        }
        return containers.filter { $0.state.isRunning }.count
    }

    var stoppedCount: Int {
        if let dash = dashboardStats, dash.containers.total > 0 {
            return dash.containers.stopped
        }
        return max(0, containers.count - runningCount)
    }

    var totalCount: Int {
        if let dash = dashboardStats, dash.containers.total > 0 {
            return dash.containers.total
        }
        return containers.count
    }

    var imagesCount: Int {
        dashboardStats?.images.total ?? images.count
    }

    var stacksCount: Int {
        dashboardStats?.stacks.total ?? stacks.count
    }

    var unhealthyCount: Int {
        max(
            dashboardStats?.containers.unhealthy ?? 0,
            containers.filter { $0.healthBadge == "Unhealthy" }.count
        )
    }

    var restartingCount: Int {
        max(
            dashboardStats?.containers.restarting ?? 0,
            containers.filter { $0.state == .restarting }.count
        )
    }

    var pausedCount: Int {
        max(
            dashboardStats?.containers.paused ?? 0,
            containers.filter { $0.state == .paused }.count
        )
    }

    var updatesAvailableCount: Int {
        max(
            dashboardStats?.containers.pendingUpdates ?? 0,
            containers.filter(\.updateAvailable).count
        )
    }

    var isOffline: Bool {
        dashboardStats?.online == false
    }

    var hasAttentionState: Bool {
        unhealthyCount > 0 || restartingCount > 0 || pausedCount > 0
    }

    var hasStorageSummary: Bool {
        guard let dash = dashboardStats else { return false }
        return dash.images.totalSize > 0
            || dash.volumes.total > 0
            || dash.volumes.totalSize > 0
            || dash.containersSize > 0
            || dash.buildCacheSize > 0
            || dash.networks.total > 0
    }

    var topByCPU: [ContainerStats] {
        Array(containerStats.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(5))
    }

    var topByMemory: [ContainerStats] {
        Array(containerStats.sorted { $0.memUsageBytes > $1.memUsageBytes }.prefix(5))
    }

    func stats(for container: DockerContainer) -> ContainerStats? {
        if let exact = containerStatsByID[container.id] {
            return exact
        }
        let short = String(container.id.prefix(12))
        if !short.isEmpty,
           let prefixHit = containerStats.first(where: {
               !$0.containerID.isEmpty && ($0.containerID.hasPrefix(short) || short.hasPrefix($0.containerID))
           }) {
            return prefixHit
        }
        return containerStatsByName[container.displayName.lowercased()]
    }

    func container(for stat: ContainerStats) -> DockerContainer? {
        if !stat.containerID.isEmpty {
            if let exact = containers.first(where: { $0.id == stat.containerID }) {
                return exact
            }
            let short = String(stat.containerID.prefix(12))
            if let prefixHit = containers.first(where: {
                !$0.id.isEmpty && ($0.id.hasPrefix(short) || stat.containerID.hasPrefix(String($0.id.prefix(12))))
            }) {
                return prefixHit
            }
        }
        if let name = stat.name, !name.isEmpty {
            let normalized = Self.stripSlash(name).lowercased()
            return containers.first(where: { $0.displayName.lowercased() == normalized })
        }
        return nil
    }

    func ioRates(for stat: ContainerStats) -> ContainerIORates? {
        guard !stat.containerID.isEmpty else { return nil }
        return ioRatesByID[stat.containerID]
    }

    /// Prioritize containers with updates, then running containers, then others.
    var recentContainers: [DockerContainer] {
        containers.sorted { a, b in
            if a.updateAvailable != b.updateAvailable { return a.updateAvailable }
            if a.state.sortPriority != b.state.sortPriority {
                return a.state.sortPriority < b.state.sortPriority
            }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }
}

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var model = DashboardModel()
    @State private var topMetric: TopConsumerMetric = .cpu

    enum TopConsumerMetric: String, CaseIterable, Identifiable {
        case cpu = "CPU"
        case memory = "Memory"
        var id: String { rawValue }
    }

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    private var pollKey: String {
        "\(appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none"))-\(appState.selectedEnvironmentID)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    headerSubtitle

                    if model.isOffline {
                        offlineBanner
                    }

                    if let error = model.errorMessage {
                        ErrorBanner(message: error) { Task { await reload() } }
                    }

                    if isRegularWidth {
                        regularTopGrid
                    } else if let usage = model.usage, usage.memTotalBytes > 0 || usage.cpuPercent > 0 {
                        usageCard(usage)
                    } else if model.isMeasuringHost && !model.isOffline {
                        measuringUsageCard
                    }

                    kpiStrip

                    if model.hasAttentionState {
                        attentionStrip
                    }

                    if appState.capabilities.contains(.containerUpdates) && model.updatesAvailableCount > 0 {
                        updatesBanner
                    }

                    if !model.containerStats.isEmpty {
                        topConsumersSection
                    }

                    if !isRegularWidth, model.hasStorageSummary, let dash = model.dashboardStats {
                        storageCard(dash)
                    }

                    if !model.containers.isEmpty {
                        recentSection
                    }

                    if !isRegularWidth, let info = model.info, info.dockerVersion != nil || info.memTotalBytes > 0 {
                        systemCard(info)
                    }
                }
                .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
                .padding(.bottom, Theme.Spacing.xl)
                .readableWidth(Theme.Layout.dashboardMaxWidth)
            }
            .background(ScreenBackground())
            .navigationTitle(appState.activeServerTitle)
            .toolbar {
                if !isRegularWidth {
                    ToolbarItem(placement: .topBarLeading) {
                        EnvironmentMenu()
                    }
                    .plainToolbarChrome()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: Theme.Spacing.md) {
                        AppearanceMenuButton()
                        NavigationLink {
                            ServerListView()
                        } label: {
                            Image(systemName: "server.rack")
                                .foregroundStyle(.secondary)
                        }
                        .hoverEffect(.highlight)
                    }
                }
                .plainToolbarChrome()
            }
            .refreshable { await reload() }
            .task(id: pollKey) {
                await reload()
                startPollingIfActive()
            }
            .onDisappear { model.stopPolling() }
            .onChange(of: appState.selectedEnvironmentID) { _, _ in model.stopPolling() }
            .onChange(of: appState.selectedServerID) { _, _ in model.stopPolling() }
            .onChange(of: appState.selectedTab) { _, newTab in
                if newTab == .overview {
                    startPollingIfActive()
                } else {
                    model.stopPolling()
                }
            }
            .onChange(of: appState.refreshTrigger) { _, _ in
                guard appState.selectedTab == .overview else { return }
                Task { await reload() }
            }
            .overlay {
                if model.isLoading && model.containers.isEmpty && model.dashboardStats == nil && !model.isMeasuringHost && model.errorMessage == nil {
                    ProgressView()
                }
            }
        }
    }

    @ViewBuilder
    private var regularTopGrid: some View {
        let hasUsage = model.usage.map { $0.memTotalBytes > 0 || $0.cpuPercent > 0 } ?? false
        let showMeasuring = !hasUsage && model.isMeasuringHost && !model.isOffline
        let hasInfo = model.info.map { $0.dockerVersion != nil || $0.memTotalBytes > 0 } ?? false
        let hasStorage = model.hasStorageSummary

        if hasUsage && hasInfo, let usage = model.usage, let info = model.info {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340), spacing: Theme.Spacing.lg)],
                spacing: Theme.Spacing.lg
            ) {
                usageCard(usage)
                systemCard(info)
            }
        } else if hasUsage && hasStorage, let usage = model.usage, let dash = model.dashboardStats {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340), spacing: Theme.Spacing.lg)],
                spacing: Theme.Spacing.lg
            ) {
                usageCard(usage)
                storageCard(dash)
            }
        } else if showMeasuring && hasStorage, let dash = model.dashboardStats {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340), spacing: Theme.Spacing.lg)],
                spacing: Theme.Spacing.lg
            ) {
                measuringUsageCard
                storageCard(dash)
            }
        } else if let usage = model.usage, hasUsage {
            usageCard(usage)
        } else if showMeasuring {
            measuringUsageCard
        } else if let info = model.info, hasInfo {
            systemCard(info)
        } else if let dash = model.dashboardStats, hasStorage {
            storageCard(dash)
        }
    }

    private var headerSubtitle: some View {
        HStack(spacing: 6) {
            Text(appState.currentEnvironmentName)
            Text("·")
            Text("\(model.totalCount) container\(model.totalCount == 1 ? "" : "s")")
            if model.isPolling && !model.isOffline {
                Text("·")
                HStack(spacing: 4) {
                    Circle()
                        .fill(Theme.Color.running)
                        .frame(width: 6, height: 6)
                    Text("LIVE")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Theme.Color.running)
                }
            }
            if appState.isReadOnly {
                Pill(text: "READ-ONLY", tint: Theme.Color.paused, systemImage: "lock.fill")
            }
            if appState.isDemoMode {
                Spacer()
                Pill(text: "DEMO", tint: Theme.Color.accent)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.top, -6)
    }

    private var offlineBanner: some View {
        Card(padding: Theme.Spacing.md, background: Theme.Color.error.opacity(0.10), border: Theme.Color.error.opacity(0.32)) {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: "wifi.slash")
                    .font(.title3)
                    .foregroundStyle(Theme.Color.error)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Environment offline")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(appState.currentEnvironmentName) is not reporting live metrics right now.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Retry") {
                    Task { await reload() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(Theme.Color.error)
                .controlSize(.mini)
            }
        }
    }

    private var measuringUsageCard: some View {
        Card(padding: Theme.Spacing.lg) {
            VStack(spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.md) {
                    Spacer(minLength: 0)
                    UsageRing(
                        fraction: 0,
                        label: "CPU",
                        value: "—",
                        subtitle: "measuring…",
                        tint: Theme.Color.accent.opacity(0.45),
                        size: isRegularWidth ? 120 : 104
                    )
                    Spacer(minLength: 0)
                    UsageRing(
                        fraction: 0,
                        label: "Memory",
                        value: "—",
                        subtitle: "measuring…",
                        tint: Theme.Color.indigo.opacity(0.45),
                        size: isRegularWidth ? 120 : 104
                    )
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.secondary)
                    Text("Measuring host metrics…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func usageCard(_ usage: HostUsage) -> some View {
        let cpu = usage.cpuFraction
        let mem = usage.memFraction
        let cpuSubtitle: String
        if let cpus = model.hostCPUCount, cpus > 0 {
            cpuSubtitle = "\(cpus) core\(cpus == 1 ? "" : "s")"
        } else if let cores = model.info?.cpuCount, cores > 0 {
            cpuSubtitle = "\(cores) core\(cores == 1 ? "" : "s")"
        } else {
            cpuSubtitle = "host total"
        }
        let memSubtitle = usage.memTotalBytes > 0
            ? "\(Format.bytes(usage.memUsedBytes)) / \(Format.bytes(usage.memTotalBytes))"
            : Format.bytes(usage.memUsedBytes)
        return Card(padding: Theme.Spacing.lg) {
            VStack(spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.md) {
                    Spacer(minLength: 0)
                    UsageRing(
                        fraction: cpu,
                        label: "CPU",
                        value: Format.cpu(usage.cpuPercent),
                        subtitle: cpuSubtitle,
                        tint: Theme.Color.accent,
                        size: isRegularWidth ? 120 : 104
                    )
                    Spacer(minLength: 0)
                    UsageRing(
                        fraction: mem,
                        label: "Memory",
                        value: Format.cpu(usage.memPercentValue),
                        subtitle: memSubtitle,
                        tint: Theme.Color.indigo,
                        size: isRegularWidth ? 120 : 104
                    )
                    Spacer(minLength: 0)
                }

                if model.cpuHistory.count >= 2 {
                    HairlineDivider()
                    HStack(spacing: Theme.Spacing.lg) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("CPU HISTORY")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(Format.cpu(usage.cpuPercent))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.Color.accent)
                            }
                            Sparkline(samples: model.cpuHistory, tint: Theme.Color.accent)
                                .frame(height: 24)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("MEM HISTORY")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(Format.cpu(usage.memPercentValue))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.Color.indigo)
                            }
                            Sparkline(samples: model.memHistory, tint: Theme.Color.indigo)
                                .frame(height: 24)
                        }
                    }
                }
            }
        }
    }

    /// 4-up KPI strip matching the sleek visual hierarchy; each tile jumps to its section.
    private var kpiStrip: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 4),
            spacing: 9
        ) {
            Button {
                Haptics.selection()
                appState.openContainers(filter: "running")
            } label: {
                MetricTile(title: "Running", value: "\(model.runningCount)",
                           systemImage: "play.fill", tint: Theme.Color.running)
            }
            .buttonStyle(ScalePressButtonStyle())
            .pointerHover()

            Button {
                Haptics.selection()
                appState.openContainers(filter: "stopped")
            } label: {
                MetricTile(title: "Stopped", value: "\(model.stoppedCount)",
                           systemImage: "stop.fill", tint: Theme.Color.stopped)
            }
            .buttonStyle(ScalePressButtonStyle())
            .pointerHover()

            Button {
                Haptics.selection()
                appState.selectedTab = .images
            } label: {
                MetricTile(title: "Images", value: "\(model.imagesCount)",
                           systemImage: "opticaldisc", tint: Theme.Color.indigo)
            }
            .buttonStyle(ScalePressButtonStyle())
            .pointerHover()

            if appState.capabilities.contains(.stacksRead) {
                Button {
                    Haptics.selection()
                    appState.selectedTab = .stacks
                } label: {
                    MetricTile(title: "Stacks", value: "\(model.stacksCount)",
                               systemImage: "square.stack.3d.up", tint: Theme.Color.accent)
                }
                .buttonStyle(ScalePressButtonStyle())
                .pointerHover()
            }
        }
    }

    private var attentionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if model.unhealthyCount > 0 {
                    Button {
                        Haptics.selection()
                        appState.openContainers(filter: "all")
                    } label: {
                        Pill(
                            text: "\(model.unhealthyCount) Unhealthy",
                            tint: Theme.Color.error,
                            systemImage: "heart.slash.fill"
                        )
                    }
                    .buttonStyle(ScalePressButtonStyle())
                }
                if model.restartingCount > 0 {
                    Button {
                        Haptics.selection()
                        appState.openContainers(filter: "all")
                    } label: {
                        Pill(
                            text: "\(model.restartingCount) Restarting",
                            tint: Theme.Color.paused,
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                    .buttonStyle(ScalePressButtonStyle())
                }
                if model.pausedCount > 0 {
                    Button {
                        Haptics.selection()
                        appState.openContainers(filter: "stopped")
                    } label: {
                        Pill(
                            text: "\(model.pausedCount) Paused",
                            tint: Theme.Color.stopped,
                            systemImage: "pause.fill"
                        )
                    }
                    .buttonStyle(ScalePressButtonStyle())
                }
            }
        }
    }

    private var updatesBanner: some View {
        Button {
            Haptics.impact(.light)
            appState.openContainers(filter: "updates")
        } label: {
            Card(padding: Theme.Spacing.md, background: Theme.Color.accentSoft, border: Theme.Color.accentBorder) {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.Color.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(model.updatesAvailableCount) container update\(model.updatesAvailableCount == 1 ? "" : "s") ready")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Tap to review or update all images")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.Color.accent)
                }
            }
        }
        .buttonStyle(ScalePressButtonStyle())
        .pointerHover()
    }

    private var topConsumersSection: some View {
        let items = topMetric == .cpu ? model.topByCPU : model.topByMemory
        let maxCPU = max(items.map(\.cpuPercent).max() ?? 1.0, 1.0)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Top Consumers") {
                HStack(spacing: 4) {
                    ForEach(TopConsumerMetric.allCases) { metric in
                        let selected = topMetric == metric
                        Button {
                            Haptics.selection()
                            withAnimation(.easeOut(duration: 0.18)) {
                                topMetric = metric
                            }
                        } label: {
                            Text(metric.rawValue)
                                .font(.system(size: 10.5, weight: .bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(selected ? Theme.Color.accentInk : .secondary)
                                .background(selected ? Theme.Color.accent : Theme.Color.surfaceRaised)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, stat in
                        let matched = model.container(for: stat)
                        let barFraction = topMetric == .cpu
                            ? min(1.0, max(0.0, stat.cpuPercent / maxCPU))
                            : stat.memPercent
                        let barTint: Color = topMetric == .cpu
                            ? Theme.Color.accent
                            : (stat.isNearMemoryLimit ? Theme.Color.error : Theme.Color.indigo)

                        Group {
                            if let matched {
                                if isRegularWidth {
                                    Button {
                                        appState.selectedContainer = matched
                                        appState.selectedTab = .containers
                                    } label: {
                                        topConsumerRow(stat: stat, fallbackName: matched.displayName, fraction: barFraction, tint: barTint)
                                    }
                                    .buttonStyle(.plain)
                                    .pointerHover(cornerRadius: Theme.Radius.md)
                                } else {
                                    NavigationLink {
                                        ContainerDetailView(container: matched)
                                    } label: {
                                        topConsumerRow(stat: stat, fallbackName: matched.displayName, fraction: barFraction, tint: barTint)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } else {
                                topConsumerRow(stat: stat, fallbackName: stat.name ?? String(stat.containerID.prefix(12)), fraction: barFraction, tint: barTint)
                            }
                        }

                        if idx < items.count - 1 {
                            HairlineDivider(inset: 14)
                        }
                    }
                }
            }
        }
    }

    private func topConsumerRow(stat: ContainerStats, fallbackName: String, fraction: Double, tint: Color) -> some View {
        let rates = model.ioRates(for: stat)
        let displayName = (stat.name?.isEmpty == false ? stat.name! : fallbackName)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let stack = stat.stack, !stack.isEmpty {
                    Text(stack)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Theme.Color.surfaceRaised)
                        .clipShape(Capsule())
                }
                if stat.isNearMemoryLimit {
                    Pill(text: "HIGH MEM", tint: Theme.Color.error)
                }
                Spacer(minLength: 4)
                if topMetric == .cpu {
                    Text(Format.cpu(stat.cpuPercent))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(Theme.Color.accent)
                } else {
                    Text("\(Format.bytes(stat.memUsageBytes)) · \(Format.cpu(stat.memoryPercentValue))")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(stat.isNearMemoryLimit ? Theme.Color.error : Theme.Color.indigo)
                }
            }

            UsageBar(fraction: fraction, tint: tint)

            if let ioText = ioSummaryText(stat: stat, rates: rates) {
                Text(ioText)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func ioSummaryText(stat: ContainerStats, rates: ContainerIORates?) -> String? {
        var parts: [String] = []
        if let rxRate = rates?.netRxBytesPerSec, let txRate = rates?.netTxBytesPerSec {
            parts.append("↓ \(Format.bytesPerSecond(rxRate)) ↑ \(Format.bytesPerSecond(txRate))")
        } else if let rx = stat.networkRxBytes, let tx = stat.networkTxBytes {
            parts.append("Net ↓ \(Format.bytes(rx)) ↑ \(Format.bytes(tx))")
        }
        if let rRate = rates?.blockReadBytesPerSec, let wRate = rates?.blockWriteBytesPerSec {
            parts.append("Disk R \(Format.bytesPerSecond(rRate)) W \(Format.bytesPerSecond(wRate))")
        } else if let r = stat.blockReadBytes, let w = stat.blockWriteBytes {
            parts.append("Disk R \(Format.bytes(r)) W \(Format.bytes(w))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    private func storageCard(_ dash: DashboardEnvironmentStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Storage & Footprint")
            Card {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    InfoRow(
                        label: "Images",
                        value: dash.images.totalSize > 0
                            ? "\(dash.images.total) · \(Format.bytes(dash.images.totalSize))"
                            : "\(dash.images.total)",
                        monospaced: true
                    )
                    if dash.volumes.total > 0 || dash.volumes.totalSize > 0 {
                        HairlineDivider()
                        InfoRow(
                            label: "Volumes",
                            value: dash.volumes.totalSize > 0
                                ? "\(dash.volumes.total) · \(Format.bytes(dash.volumes.totalSize))"
                                : "\(dash.volumes.total)",
                            monospaced: true
                        )
                    }
                    if dash.containersSize > 0 {
                        HairlineDivider()
                        InfoRow(label: "Containers Layer", value: Format.bytes(dash.containersSize), monospaced: true)
                    }
                    if dash.buildCacheSize > 0 {
                        HairlineDivider()
                        InfoRow(label: "Build Cache", value: Format.bytes(dash.buildCacheSize), monospaced: true)
                    }
                    if dash.networks.total > 0 {
                        HairlineDivider()
                        InfoRow(label: "Networks", value: "\(dash.networks.total)", monospaced: true)
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Recent") {
                Button("See all") {
                    appState.openContainers(filter: "all")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.Color.accent)
            }

            if isRegularWidth {
                let items = Array(model.recentContainers.prefix(6))
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.Spacing.md)],
                    spacing: Theme.Spacing.md
                ) {
                    ForEach(items) { container in
                        Button {
                            appState.selectedContainer = container
                            appState.selectedTab = .containers
                        } label: {
                            Card(padding: 14) {
                                CompactContainerRow(
                                    container: container,
                                    cpuPercent: model.stats(for: container)?.cpuPercent ?? model.usage?.perContainerCPU[container.id]
                                )
                            }
                        }
                        .buttonStyle(.plain)
                        .pointerHover()
                    }
                }
            } else {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        let items = Array(model.recentContainers.prefix(5))
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, container in
                            NavigationLink {
                                ContainerDetailView(container: container)
                            } label: {
                                CompactContainerRow(
                                    container: container,
                                    cpuPercent: model.stats(for: container)?.cpuPercent ?? model.usage?.perContainerCPU[container.id]
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)

                            if idx < items.count - 1 {
                                HairlineDivider(inset: 14)
                            }
                        }
                    }
                }
            }
        }
    }

    private func systemCard(_ info: SystemInfo) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Host")
            Card {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    InfoRow(label: "Docker", value: info.dockerVersion ?? "—", monospaced: true)
                    HairlineDivider()
                    InfoRow(label: "OS", value: info.osName ?? "—")
                    HairlineDivider()
                    InfoRow(label: "Memory", value: Format.bytes(info.memTotalBytes), monospaced: true)
                    HairlineDivider()
                    InfoRow(label: "CPUs", value: "\(info.cpuCount)", monospaced: true)
                }
            }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client, key: pollKey) {
            publishWidgetSnapshot()
        }
        publishWidgetSnapshot()
    }

    private func startPollingIfActive() {
        guard appState.selectedTab == .overview, let client = appState.client else { return }
        model.startPolling(client, key: pollKey, intervalSeconds: 3.0) {
            publishWidgetSnapshot()
        }
    }

    private func publishWidgetSnapshot() {
        let top = model.recentContainers.prefix(6).map {
            SnapshotContainer(name: $0.displayName, running: $0.state.isRunning)
        }
        let snapshot = LongshoreSnapshot(
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName,
            running: model.runningCount,
            stopped: model.stoppedCount,
            images: model.imagesCount,
            updatesAvailable: model.updatesAvailableCount,
            cpuFraction: model.usage?.cpuFraction,
            memFraction: model.usage?.memFraction,
            top: Array(top),
            updated: Date()
        )
        WidgetBridge.write(snapshot)
    }
}

// MARK: - Compact Container Row (shared by Dashboard + Containers)

struct CompactContainerRow: View {
    let container: DockerContainer
    var cpuPercent: Double?

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            StatusDot(state: container.state, size: 9)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(container.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let stack = container.stackName {
                        Text(stack)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Theme.Color.surfaceRaised)
                            .clipShape(Capsule())
                    }
                }

                Text(container.image)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.Spacing.sm)

            trailingBadge
        }
        .opacity(container.state == .exited || container.state == .dead ? 0.62 : 1)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var trailingBadge: some View {
        if container.updateAvailable {
            Pill(text: "UPDATE", tint: Theme.Color.accent, filled: true, systemImage: "arrow.up")
        } else if container.state.isRunning, let cpu = cpuPercent {
            Text(Format.cpu(cpu))
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(.secondary)
        } else {
            Text(container.state.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(container.state == .paused ? Theme.Color.paused : .secondary)
        }
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return DashboardView().environment(state)
}
