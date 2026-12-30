import SwiftUI

@MainActor
@Observable
final class FleetDashboardModel {
    var entriesByID: [String: DashboardEnvironmentStats] = [:]
    var orderedIDs: [String] = []
    var isStreaming = false
    var isPolling = false
    var errorMessage: String?

    private var streamTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var activeKey: String?

    var orderedEntries: [DashboardEnvironmentStats] {
        orderedIDs.compactMap { entriesByID[$0] }
    }

    var totalCount: Int { orderedEntries.count }
    var onlineCount: Int { orderedEntries.filter(\.online).count }
    var attentionCount: Int { orderedEntries.filter(\.needsAttention).count }

    func seed(from environments: [DockerEnvironment]) {
        guard !environments.isEmpty else { return }
        var added = false
        for env in environments where entriesByID[env.id] == nil {
            entriesByID[env.id] = DashboardEnvironmentStats(
                id: env.id,
                name: env.name,
                host: env.hostname,
                connectionType: env.type,
                online: env.isOnline,
                containers: .init(
                    total: env.totalContainers ?? 0,
                    running: env.runningContainers ?? 0
                )
            )
            added = true
        }
        if orderedIDs.isEmpty || added {
            recomputeOrder()
        }
    }

    func refresh(_ client: any ContainerBackend, seedEnvironments: [DockerEnvironment]) async {
        if entriesByID.isEmpty {
            seed(from: seedEnvironments)
        }
        streamTask?.cancel()
        streamTask = nil
        errorMessage = nil
        await consumeRound(client)
    }

    func startPolling(
        _ client: any ContainerBackend,
        key: String,
        seedEnvironments: [DockerEnvironment],
        intervalSeconds: Double = 8.0
    ) {
        pollTask?.cancel()
        pollTask = nil
        if activeKey != key {
            streamTask?.cancel()
            streamTask = nil
            entriesByID = [:]
            orderedIDs = []
            errorMessage = nil
            activeKey = key
            seed(from: seedEnvironments)
        } else if entriesByID.isEmpty {
            seed(from: seedEnvironments)
        }

        isPolling = true
        let sleepSeconds = max(5.0, intervalSeconds)

        streamTask = Task { [weak self] in
            await self?.consumeRound(client)
        }

        pollTask = Task { [weak self] in
            if let initial = self?.streamTask {
                await initial.value
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(sleepSeconds))
                guard !Task.isCancelled, let self else { break }
                await self.consumeRound(client)
            }
            self?.isPolling = false
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        isPolling = false
    }

    private func consumeRound(_ client: any ContainerBackend) async {
        isStreaming = true
        var receivedAny = false
        var streamErrored = false

        if let stream = client.dashboardStatsStream() {
            do {
                for try await entry in stream {
                    guard !Task.isCancelled else {
                        isStreaming = false
                        return
                    }
                    guard !entry.id.isEmpty else { continue }
                    receivedAny = true
                    merge(entry)
                }
            } catch {
                if Task.isCancelled {
                    isStreaming = false
                    return
                }
                streamErrored = true
                if entriesByID.isEmpty {
                    errorMessage = error.localizedDescription
                }
            }
        } else {
            streamErrored = true
        }

        if !Task.isCancelled && (streamErrored || !receivedAny) {
            do {
                let fallback = try await client.allDashboardStats()
                if !fallback.isEmpty {
                    errorMessage = nil
                    for entry in fallback where !entry.id.isEmpty {
                        merge(entry)
                    }
                }
            } catch {
                if !Task.isCancelled && entriesByID.isEmpty {
                    errorMessage = error.localizedDescription
                }
            }
        }

        if !Task.isCancelled {
            recomputeOrder()
            isStreaming = false
        }
    }

    private func merge(_ incoming: DashboardEnvironmentStats) {
        if let existing = entriesByID[incoming.id] {
            var updated = incoming
            if updated.name.isEmpty { updated.name = existing.name }
            if updated.host == nil { updated.host = existing.host }
            if updated.connectionType == nil { updated.connectionType = existing.connectionType }
            if updated.icon == nil { updated.icon = existing.icon }
            // Keep previously measured host metrics if an early stub frame arrives
            // while an online host is being re-sampled during a refresh.
            if updated.online && !updated.hasMetrics && existing.hasMetrics {
                updated.metrics = existing.metrics
            }
            entriesByID[incoming.id] = updated
        } else {
            entriesByID[incoming.id] = incoming
            // Append new environments at the end during streaming to avoid
            // reshuffling cards mid-round; recomputeOrder() sorts once finished.
            orderedIDs.append(incoming.id)
        }
    }

    private func recomputeOrder() {
        let sorted = entriesByID.values.sorted { a, b in
            if a.attentionPriority != b.attentionPriority {
                return a.attentionPriority < b.attentionPriority
            }
            let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return a.id < b.id
        }
        orderedIDs = sorted.map(\.id)
    }
}

struct FleetDashboardView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var isSheet: Bool = false

    @State private var model = FleetDashboardModel()

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }
    private var hPad: CGFloat {
        Theme.Layout.horizontalPadding(for: horizontalSizeClass)
    }
    private var pollKey: String {
        appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    summaryHeader

                    if let error = model.errorMessage {
                        ErrorBanner(message: error) {
                            Task { await manualRefresh() }
                        }
                    }

                    if model.orderedEntries.isEmpty && !model.isStreaming {
                        EmptyStateView(
                            title: "No Environments",
                            message: "No Docker environments were reported by this server.",
                            systemImage: "rectangle.3.group"
                        )
                        .frame(minHeight: 260)
                    } else if isRegularWidth {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 340), spacing: Theme.Spacing.md)],
                            spacing: Theme.Spacing.md
                        ) {
                            ForEach(model.orderedEntries) { entry in
                                environmentCardButton(entry)
                            }
                        }
                    } else {
                        LazyVStack(spacing: Theme.Spacing.md) {
                            ForEach(model.orderedEntries) { entry in
                                environmentCardButton(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.bottom, Theme.Spacing.xl)
                .readableWidth(Theme.Layout.dashboardMaxWidth)
            }
            .background(ScreenBackground())
            .navigationTitle("Fleet")
            .toolbar {
                if isSheet {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            model.stop()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                    .plainToolbarChrome()
                }
            }
            .refreshable { await manualRefresh() }
            .task(id: pollKey) { startFleet() }
            .onDisappear { model.stop() }
            .onChange(of: appState.selectedServerID) { _, _ in model.stop() }
            .onChange(of: appState.selectedTab) { _, newTab in
                if !isSheet {
                    if newTab == .fleet {
                        startFleet()
                    } else {
                        model.stop()
                    }
                }
            }
            .onChange(of: appState.refreshTrigger) { _, _ in
                guard isSheet || appState.selectedTab == .fleet else { return }
                Task { await manualRefresh() }
            }
            .overlay {
                if model.isStreaming && model.orderedEntries.isEmpty {
                    ProgressView()
                }
            }
        }
    }

    private var summaryHeader: some View {
        HStack(spacing: 6) {
            Text("\(model.totalCount) environment\(model.totalCount == 1 ? "" : "s")")
            Text("·")
            Text("\(model.onlineCount) online")
            Text("·")
            Text("\(model.attentionCount) \(model.attentionCount == 1 ? "needs" : "need") attention")
                .foregroundStyle(model.attentionCount > 0 ? Theme.Color.accent : .secondary)

            if model.isPolling || model.isStreaming {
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

            if appState.isDemoMode {
                Spacer()
                Pill(text: "DEMO", tint: Theme.Color.accent)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.top, -6)
    }

    private func environmentCardButton(_ entry: DashboardEnvironmentStats) -> some View {
        Button {
            Haptics.selection()
            model.stop()
            appState.openEnvironment(entry.id, on: appState.selectedServerID)
            if isSheet {
                dismiss()
            }
        } label: {
            environmentCard(entry)
        }
        .buttonStyle(ScalePressButtonStyle())
        .pointerHover()
    }

    private func environmentCard(_ entry: DashboardEnvironmentStats) -> some View {
        let isCurrent = entry.id == appState.selectedEnvironmentID
        let subtitle = hostSubtitle(for: entry)
        let hasAttentionBadges = entry.containers.unhealthy > 0
            || entry.containers.restarting > 0
            || entry.containers.pendingUpdates > 0

        return Card(
            padding: 15,
            background: isCurrent ? Theme.Color.accentSoft : Theme.Color.surface,
            border: isCurrent ? Theme.Color.accentBorder : Theme.Color.border
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Circle()
                        .fill(entry.online ? Theme.Color.running : Theme.Color.error)
                        .frame(width: 9, height: 9)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.name.isEmpty ? "Environment \(entry.id)" : entry.name)
                                .font(.body.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if isCurrent {
                                Pill(text: "CURRENT", tint: Theme.Color.accent)
                            }
                        }
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    if entry.online {
                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(entry.containers.running) / \(entry.containers.total)")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                Text("running")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    } else {
                        Pill(text: "OFFLINE", tint: Theme.Color.error)
                    }
                }

                if hasAttentionBadges {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if entry.containers.unhealthy > 0 {
                                Pill(
                                    text: "\(entry.containers.unhealthy) Unhealthy",
                                    tint: Theme.Color.error,
                                    systemImage: "heart.slash.fill"
                                )
                            }
                            if entry.containers.restarting > 0 {
                                Pill(
                                    text: "\(entry.containers.restarting) Restarting",
                                    tint: Theme.Color.paused,
                                    systemImage: "arrow.triangle.2.circlepath"
                                )
                            }
                            if entry.containers.pendingUpdates > 0 {
                                Pill(
                                    text: "\(entry.containers.pendingUpdates) Update\(entry.containers.pendingUpdates == 1 ? "" : "s")",
                                    tint: Theme.Color.accent,
                                    filled: true,
                                    systemImage: "arrow.up"
                                )
                            }
                        }
                    }
                }

                if entry.online {
                    if entry.hasMetrics {
                        HStack(spacing: Theme.Spacing.md) {
                            metricBar(
                                label: "CPU",
                                value: Format.cpu(entry.metrics.cpuPercent),
                                fraction: entry.cpuFraction,
                                tint: Theme.Color.accent,
                                footnote: nil
                            )
                            metricBar(
                                label: "MEM",
                                value: Format.cpu(entry.memPercentValue),
                                fraction: entry.memFraction,
                                tint: Theme.Color.indigo,
                                footnote: entry.metrics.memoryUsed > 0 ? Format.bytes(entry.metrics.memoryUsed) : nil
                            )
                        }
                    } else {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.secondary)
                            Text("measuring…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("offline —")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(entry.online ? 1 : 0.62)
    }

    private func metricBar(
        label: String,
        value: String,
        fraction: Double,
        tint: Color,
        footnote: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                if let footnote {
                    Text("· \(footnote)")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(value)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(tint)
            }
            UsageBar(fraction: fraction, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hostSubtitle(for entry: DashboardEnvironmentStats) -> String? {
        if let host = entry.host, !host.isEmpty {
            return host
        }
        if let type = entry.connectionType, !type.isEmpty {
            return type
        }
        return nil
    }

    private func startFleet() {
        guard let client = appState.client, appState.canShowFleet else { return }
        model.startPolling(
            client,
            key: pollKey,
            seedEnvironments: appState.environments,
            intervalSeconds: 8.0
        )
    }

    private func manualRefresh() async {
        guard let client = appState.client, appState.canShowFleet else { return }
        await model.refresh(client, seedEnvironments: appState.environments)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return FleetDashboardView().environment(state)
}
