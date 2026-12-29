import SwiftUI

@MainActor
@Observable
final class DashboardModel {
    var info: SystemInfo?
    var containers: [DockerContainer] = []
    var images: [DockerImage] = []
    var stacks: [ComposeStack] = []
    var usage: HostUsage?
    var isLoading = false
    var errorMessage: String?

    func load(_ client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        async let infoResult = client.systemInfo()
        async let stacksResult = client.stacks()
        async let imagesResult = client.images()
        do {
            let conts = try await client.containers()
            self.containers = conts
            self.info = try? await infoResult
            self.stacks = (try? await stacksResult) ?? []
            self.images = (try? await imagesResult) ?? []
            let runningIDs = conts.filter { $0.state.isRunning }.map(\.id)
            self.usage = try? await client.hostUsage(running: runningIDs)
        } catch {
            errorMessage = error.localizedDescription
            _ = try? await infoResult
            _ = try? await stacksResult
            _ = try? await imagesResult
        }
        isLoading = false
    }

    var runningCount: Int { containers.filter { $0.state.isRunning }.count }
    var stoppedCount: Int { max(0, containers.count - runningCount) }
    var totalCount: Int { containers.count }
    var updatesAvailableCount: Int { containers.filter(\.updateAvailable).count }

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

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    headerSubtitle

                    if let error = model.errorMessage {
                        ErrorBanner(message: error) { Task { await reload() } }
                    }

                    if isRegularWidth {
                        regularTopGrid
                    } else if let usage = model.usage, usage.memTotalBytes > 0 || usage.cpuPercent > 0 {
                        usageCard(usage)
                    }

                    kpiStrip

                    if appState.capabilities.contains(.containerUpdates) && model.updatesAvailableCount > 0 {
                        updatesBanner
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
            .task { await reload() }
            .onChange(of: appState.refreshTrigger) { _, _ in
                guard appState.selectedTab == .overview else { return }
                Task { await reload() }
            }
            .overlay {
                if model.isLoading && model.containers.isEmpty && model.errorMessage == nil {
                    ProgressView()
                }
            }
        }
    }

    @ViewBuilder
    private var regularTopGrid: some View {
        let hasUsage = model.usage.map { $0.memTotalBytes > 0 || $0.cpuPercent > 0 } ?? false
        let hasInfo = model.info.map { $0.dockerVersion != nil || $0.memTotalBytes > 0 } ?? false

        if hasUsage && hasInfo, let usage = model.usage, let info = model.info {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340), spacing: Theme.Spacing.lg)],
                spacing: Theme.Spacing.lg
            ) {
                usageCard(usage)
                systemCard(info)
            }
        } else if let usage = model.usage, hasUsage {
            usageCard(usage)
        } else if let info = model.info, hasInfo {
            systemCard(info)
        }
    }

    private var headerSubtitle: some View {
        HStack(spacing: 6) {
            Text(appState.currentEnvironmentName)
            Text("·")
            Text("\(model.totalCount) container\(model.totalCount == 1 ? "" : "s")")
            if appState.isDemoMode {
                Spacer()
                Pill(text: "DEMO", tint: Theme.Color.accent)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.top, -6)
    }

    private func usageCard(_ usage: HostUsage) -> some View {
        let cores = max(model.info?.cpuCount ?? 1, 1)
        let cpu = usage.cpuFraction(cpuCount: cores)
        let memSubtitle = usage.memTotalBytes > 0
            ? "\(Format.bytes(usage.memUsedBytes)) / \(Format.bytes(usage.memTotalBytes))"
            : Format.bytes(usage.memUsedBytes)
        return Card(padding: Theme.Spacing.lg) {
            HStack(spacing: Theme.Spacing.md) {
                Spacer(minLength: 0)
                UsageRing(
                    fraction: cpu,
                    label: "CPU",
                    value: Format.percent(cpu),
                    subtitle: "\(cores) core\(cores == 1 ? "" : "s")",
                    tint: Theme.Color.accent,
                    size: isRegularWidth ? 120 : 104
                )
                Spacer(minLength: 0)
                UsageRing(
                    fraction: usage.memFraction,
                    label: "Memory",
                    value: Format.percent(usage.memFraction),
                    subtitle: memSubtitle,
                    tint: Theme.Color.indigo,
                    size: isRegularWidth ? 120 : 104
                )
                Spacer(minLength: 0)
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
                MetricTile(title: "Images", value: "\(model.images.count)",
                           systemImage: "opticaldisc", tint: Theme.Color.indigo)
            }
            .buttonStyle(ScalePressButtonStyle())
            .pointerHover()

            if appState.capabilities.contains(.stacksRead) {
                Button {
                    Haptics.selection()
                    appState.selectedTab = .stacks
                } label: {
                    MetricTile(title: "Stacks", value: "\(model.stacks.count)",
                               systemImage: "square.stack.3d.up", tint: Theme.Color.accent)
                }
                .buttonStyle(ScalePressButtonStyle())
                .pointerHover()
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
                                    cpuPercent: model.usage?.perContainerCPU[container.id]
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
                                    cpuPercent: model.usage?.perContainerCPU[container.id]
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
        await model.load(client)
        publishWidgetSnapshot()
    }

    private func publishWidgetSnapshot() {
        let top = model.recentContainers.prefix(6).map {
            SnapshotContainer(name: $0.displayName, running: $0.state.isRunning)
        }
        let cores = max(model.info?.cpuCount ?? 1, 1)
        let cpuFrac = model.usage?.cpuFraction(cpuCount: cores)
        let memFrac = model.usage?.memFraction
        let snapshot = LongshoreSnapshot(
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName,
            running: model.runningCount,
            stopped: model.stoppedCount,
            images: model.images.count,
            updatesAvailable: model.updatesAvailableCount,
            cpuFraction: cpuFrac,
            memFraction: memFrac,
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
