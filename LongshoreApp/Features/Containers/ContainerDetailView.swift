import SwiftUI
import UIKit

@MainActor
@Observable
final class ContainerDetailModel {
    var container: DockerContainer
    var stats: ContainerStats?
    var ioRates: ContainerIORates = .init()
    var inspect: ContainerInspect?
    var cpuHistory: [Double] = []
    var memHistory: [Double] = []
    var statusMessage: String?
    var errorMessage: String?
    var isBusy = false
    var isLoadingInspect = false

    private var pollTask: Task<Void, Never>?
    private var previousStats: ContainerStats?
    private var previousStatsAt: Date?

    init(container: DockerContainer) {
        self.container = container
    }

    func startPolling(_ client: any ContainerBackend, intervalSeconds: Double) {
        stopPolling()
        let id = container.id
        let short = String(id.prefix(12))
        let displayName = container.displayName.lowercased()
        pollTask = Task {
            while !Task.isCancelled {
                var fetched: ContainerStats?
                if let all = try? await client.containerStatsAll(), !all.isEmpty {
                    fetched = all.first(where: { stat in
                        if !stat.containerID.isEmpty {
                            if stat.containerID == id || stat.containerID.hasPrefix(short) || id.hasPrefix(String(stat.containerID.prefix(12))) {
                                return true
                            }
                        }
                        if let name = stat.name {
                            let clean = name.hasPrefix("/") ? String(name.dropFirst()) : name
                            return clean.lowercased() == displayName
                        }
                        return false
                    })
                }
                if fetched == nil {
                    fetched = try? await client.stats(for: id)
                }
                if let s = fetched {
                    let now = Date()
                    if let prev = self.previousStats, let prevAt = self.previousStatsAt {
                        self.ioRates = ContainerIORates.diff(from: prev, to: s, elapsed: now.timeIntervalSince(prevAt))
                    }
                    self.previousStats = s
                    self.previousStatsAt = now
                    self.stats = s
                    self.cpuHistory.append(min(1, s.cpuPercent / 100))
                    self.memHistory.append(s.memPercent)
                    if self.cpuHistory.count > 24 { self.cpuHistory.removeFirst() }
                    if self.memHistory.count > 24 { self.memHistory.removeFirst() }
                }
                try? await Task.sleep(for: .seconds(max(1, intervalSeconds)))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        previousStatsAt = nil
    }

    func loadInspect(_ client: any ContainerBackend) async {
        isLoadingInspect = true
        defer { isLoadingInspect = false }
        inspect = try? await client.inspectContainer(id: container.id)
    }

    func perform(_ action: ContainerAction, client: any ContainerBackend) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await client.perform(action, on: container.id)
            Haptics.notify(.success)
            statusMessage = "\(action.label) succeeded."
            if action != .remove {
                await refreshContainer(client: client, fallbackAction: action)
            }
            return true
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            return false
        }
    }

    func refreshAfterUpdate(client: any ContainerBackend) async {
        await refreshContainer(client: client, fallbackAction: nil)
        if client.isDemo {
            container.updateAvailable = false
        }
    }

    private func refreshContainer(client: any ContainerBackend, fallbackAction: ContainerAction?) async {
        if client.isDemo, let action = fallbackAction {
            switch action {
            case .start, .unpause, .restart:
                container.stateRaw = "running"
                container.status = "Up just now"
            case .stop, .kill:
                container.stateRaw = "exited"
                container.status = "Exited (0) just now"
            case .pause:
                container.stateRaw = "paused"
                container.status = "Paused"
            case .remove:
                break
            }
            return
        }
        let cleanName = container.displayName.lowercased()
        if let list = try? await client.containers(),
           let updated = list.first(where: { $0.id == container.id })
                ?? list.first(where: { $0.displayName.lowercased() == cleanName }) {
            container = updated
        }
        inspect = try? await client.inspectContainer(id: container.id)
    }
}

struct ContainerDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("longshore.pollInterval") private var pollInterval: Double = 2.0

    @State private var model: ContainerDetailModel
    @State private var confirmingAction: ContainerAction?
    @State private var showingRecreate = false
    @State private var showSecrets = false
    @State private var showEnvSection = false
    @State private var navigateToLogs = false
    @State private var navigateToTerminal = false

    private var container: DockerContainer { model.container }
    private var isRegularWidth: Bool { horizontalSizeClass == .regular }
    private var serverKey: String {
        appState.isDemoMode ? "demo" : (appState.selectedServerID?.uuidString ?? "")
    }
    private var envKey: String {
        appState.client?.environmentID ?? appState.selectedEnvironmentID
    }
    private var isUpdatingThisContainer: Bool {
        UpdateCoordinator.shared.isUpdatingContainer(container, serverID: serverKey, environmentID: envKey)
    }

    init(container: DockerContainer) {
        _model = State(initialValue: ContainerDetailModel(container: container))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                headerSection

                if let error = model.errorMessage {
                    ErrorBanner(message: error)
                }

                if isUpdatingThisContainer {
                    updateProgressCard
                } else if appState.capabilities.contains(.containerUpdates) && container.updateAvailable && !appState.isReadOnly {
                    updateCTA
                }

                if container.state.isRunning, let stats = model.stats {
                    statsCard(stats)
                }

                quickActionsBar

                if let ports = container.ports, !ports.isEmpty {
                    portsSection(ports)
                }

                if let inspect = model.inspect {
                    if isRegularWidth && !inspect.mounts.isEmpty && !inspect.networks.isEmpty {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 300), spacing: Theme.Spacing.lg)],
                            spacing: Theme.Spacing.lg
                        ) {
                            mountsSection(inspect.mounts)
                            networksSection(inspect.networks)
                        }
                    } else {
                        if !inspect.mounts.isEmpty { mountsSection(inspect.mounts) }
                        if !inspect.networks.isEmpty { networksSection(inspect.networks) }
                    }
                    if !inspect.env.isEmpty { envSection(inspect.env) }
                }

                detailsSection
                secondaryActionsSection
            }
            .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
            .readableWidth(Theme.Layout.readableMaxWidth)
        }
        .background(ScreenBackground())
        .navigationTitle(container.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                StatusPill(text: container.state.label, color: container.state.color)
            }
            .plainToolbarChrome()
        }
        .navigationDestination(isPresented: $navigateToLogs) {
            ContainerLogsView(container: container)
        }
        .navigationDestination(isPresented: $navigateToTerminal) {
            ContainerTerminalView(container: container)
        }
        .task {
            guard let client = appState.client else { return }
            if container.state.isRunning {
                model.startPolling(client, intervalSeconds: pollInterval)
            }
            await model.loadInspect(client)
            consumePendingRoute()
        }
        .onChange(of: appState.pendingContainerRoute) { _, _ in
            consumePendingRoute()
        }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .containers, let client = appState.client else { return }
            Task { await model.loadInspect(client) }
        }
        .onChange(of: container.state) { _, newState in
            guard let client = appState.client else { return }
            if newState.isRunning {
                model.startPolling(client, intervalSeconds: pollInterval)
            } else {
                model.stopPolling()
                model.stats = nil
            }
        }
        .onDisappear { model.stopPolling() }
        .sheet(isPresented: $showingRecreate) {
            CreateContainerView(basedOn: container)
        }
        .confirmationDialog(
            "\(confirmingAction?.label ?? "Action") \(container.displayName)?",
            isPresented: confirmBinding,
            titleVisibility: .visible
        ) {
            if let action = confirmingAction {
                Button(action.label, role: action.isDestructive ? .destructive : nil) {
                    Task { await run(action) }
                }
            }
        } message: {
            if confirmingAction == .remove {
                Text("This permanently deletes the container. Named volumes are preserved.")
            } else if confirmingAction == .kill {
                Text("Sends SIGKILL immediately without graceful shutdown.")
            }
        }
        .toast($model.statusMessage)
        .onChange(of: UpdateCoordinator.shared.lastOutcome) { _, outcome in
            guard let outcome, outcome.serverID == serverKey, outcome.environmentID == envKey else { return }
            switch outcome.kind {
            case .succeeded:
                Task {
                    if let client = appState.client {
                        await model.refreshAfterUpdate(client: client)
                        if appState.selectedContainer?.id == container.id {
                            appState.selectedContainer = model.container
                        }
                    }
                    model.statusMessage = outcome.message
                }
            case .softPending:
                Task {
                    if let client = appState.client {
                        await model.refreshAfterUpdate(client: client)
                    }
                    model.statusMessage = outcome.message
                }
            case .failed:
                model.errorMessage = outcome.message
            }
        }
    }

    // MARK: Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(container.image)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            HStack(spacing: Theme.Spacing.sm) {
                if let status = container.status {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let health = container.healthBadge {
                    Pill(text: health, tint: health == "Healthy" ? Theme.Color.running : Theme.Color.paused)
                }
            }
        }
    }

    // MARK: Update CTA

    private var updateProgressCard: some View {
        let detail = UpdateCoordinator.shared.statusDetail(serverID: serverKey, environmentID: envKey)
            ?? "Pulling the latest image and recreating."
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.md) {
                ProgressView().controlSize(.small)
                    .tint(Theme.Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Updating \(container.displayName)…")
                        .font(.subheadline.weight(.semibold))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            IndeterminateProgressBar()
        }
        .padding(Theme.Spacing.md)
        .background(Theme.Color.accentSoft)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.accentBorder, lineWidth: 1)
        )
    }

    private var updateCTA: some View {
        Button {
            Haptics.impact(.medium)
            Task { await runUpdate() }
        } label: {
            HStack(spacing: 8) {
                if model.isBusy {
                    ProgressView().tint(Theme.Color.accentInk)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.body.weight(.semibold))
                }
                Text("Update container")
                    .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(Theme.Color.accentInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.Color.accent)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(ScalePressButtonStyle())
        .pointerHover(cornerRadius: Theme.Radius.md)
        .disabled(model.isBusy)
    }

    // MARK: Live Stats

    private func statsCard(_ stats: ContainerStats) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("CPU")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if model.cpuHistory.count >= 2 {
                            Sparkline(samples: model.cpuHistory, tint: Theme.Color.accent)
                                .frame(width: 72, height: 18)
                        }
                        Text(Format.cpu(stats.cpuPercent))
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .monospacedDigit()
                    }
                    UsageBar(fraction: min(1, stats.cpuPercent / 100), tint: Theme.Color.accent)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        HStack(spacing: 6) {
                            Text("MEMORY")
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(1.1)
                                .foregroundStyle(.secondary)
                            if stats.isNearMemoryLimit {
                                Pill(text: "Near Limit", tint: Theme.Color.error)
                            }
                        }
                        Spacer()
                        if model.memHistory.count >= 2 {
                            Sparkline(
                                samples: model.memHistory,
                                tint: stats.isNearMemoryLimit ? Theme.Color.error : Theme.Color.indigo
                            )
                            .frame(width: 72, height: 18)
                        }
                        Text("\(Format.bytes(stats.memUsageBytes)) / \(Format.bytes(stats.memLimitBytes)) (\(Format.cpu(stats.memoryPercentValue)))")
                            .font(.caption.monospaced())
                            .foregroundStyle(stats.isNearMemoryLimit ? Theme.Color.error : .secondary)
                    }
                    UsageBar(
                        fraction: stats.memPercent,
                        tint: stats.isNearMemoryLimit ? Theme.Color.error : Theme.Color.indigo
                    )
                }

                if stats.hasNetworkIO {
                    HairlineDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("NETWORK I/O")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Theme.Spacing.md) {
                            ioMetric(
                                label: "Rx",
                                systemImage: "arrow.down",
                                total: stats.networkRxBytes,
                                rate: model.ioRates.netRxBytesPerSec,
                                tint: Theme.Color.running
                            )
                            ioMetric(
                                label: "Tx",
                                systemImage: "arrow.up",
                                total: stats.networkTxBytes,
                                rate: model.ioRates.netTxBytesPerSec,
                                tint: Theme.Color.accent
                            )
                        }
                    }
                }

                if stats.hasBlockIO {
                    HairlineDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("BLOCK I/O")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Theme.Spacing.md) {
                            ioMetric(
                                label: "Read",
                                systemImage: "arrow.down.doc",
                                total: stats.blockReadBytes,
                                rate: model.ioRates.blockReadBytesPerSec,
                                tint: Theme.Color.indigo
                            )
                            ioMetric(
                                label: "Write",
                                systemImage: "arrow.up.doc",
                                total: stats.blockWriteBytes,
                                rate: model.ioRates.blockWriteBytesPerSec,
                                tint: Theme.Color.paused
                            )
                        }
                    }
                }
            }
        }
    }

    private func ioMetric(
        label: String,
        systemImage: String,
        total: Double?,
        rate: Double?,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if let rate {
                Text(Format.bytesPerSecond(rate))
                    .font(.subheadline.monospaced().weight(.bold))
                    .foregroundStyle(.primary)
                if let total {
                    Text("\(Format.bytes(total)) total")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            } else if let total {
                Text(Format.bytes(total))
                    .font(.subheadline.monospaced().weight(.bold))
                    .foregroundStyle(.primary)
                Text("cumulative")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Quick 5-up Action Bar (matches detail.png)

    private var quickActionsBar: some View {
        let mutatingDisabled = model.isBusy || appState.isReadOnly
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Actions") {
                if appState.isReadOnly {
                    Pill(text: "READ-ONLY", tint: Theme.Color.paused, systemImage: "lock.fill")
                }
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                spacing: 8
            ) {
                if container.state.isRunning {
                    IconActionButton(label: "Restart", systemImage: "arrow.clockwise", isDisabled: mutatingDisabled) {
                        Task { await run(.restart) }
                    }
                    IconActionButton(label: "Stop", systemImage: "stop.fill", isDisabled: mutatingDisabled) {
                        Task { await run(.stop) }
                    }
                    IconActionButton(label: "Pause", systemImage: "pause.fill", isDisabled: mutatingDisabled) {
                        Task { await run(.pause) }
                    }
                } else if container.state == .paused {
                    IconActionButton(label: "Resume", systemImage: "play.fill", tint: Theme.Color.running, isDisabled: mutatingDisabled) {
                        Task { await run(.unpause) }
                    }
                    IconActionButton(label: "Restart", systemImage: "arrow.clockwise", isDisabled: mutatingDisabled) {
                        Task { await run(.restart) }
                    }
                    IconActionButton(label: "Stop", systemImage: "stop.fill", isDisabled: mutatingDisabled) {
                        Task { await run(.stop) }
                    }
                } else {
                    IconActionButton(label: "Start", systemImage: "play.fill", tint: Theme.Color.running, isDisabled: mutatingDisabled) {
                        Task { await run(.start) }
                    }
                    IconActionButton(label: "Recreate", systemImage: "plus.square.on.square", isDisabled: mutatingDisabled) {
                        showingRecreate = true
                    }
                    IconActionButton(label: "Remove", systemImage: "trash.fill", tint: Theme.Color.error, isDisabled: mutatingDisabled) {
                        confirmingAction = .remove
                    }
                }

                IconActionButton(
                    label: "Shell",
                    systemImage: "terminal",
                    isDisabled: !container.state.isRunning || !appState.capabilities.contains(.exec)
                ) {
                    navigateToTerminal = true
                }
                IconActionButton(
                    label: "Logs",
                    systemImage: "doc.plaintext",
                    isDisabled: !appState.capabilities.contains(.logs)
                ) {
                    navigateToLogs = true
                }
            }
        }
    }

    // MARK: Ports Card (matches detail.png)

    private func portsSection(_ ports: [PortMapping]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Ports")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(ports.enumerated()), id: \.element.id) { idx, port in
                        Button {
                            UIPasteboard.general.string = port.description
                            Haptics.impact(.light)
                            model.statusMessage = "Copied \(port.description)"
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "powerplug")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if let pub = port.publicPort {
                                    Text("\(pub)")
                                        .font(.subheadline.monospaced().weight(.medium))
                                    Image(systemName: "arrow.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                Text("\(port.privatePort)")
                                    .font(.subheadline.monospaced().weight(.medium))
                                Spacer()
                                Text(port.type ?? "tcp")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 13)
                        }
                        .buttonStyle(.plain)
                        .pointerHover(cornerRadius: Theme.Radius.md)

                        if idx < ports.count - 1 {
                            HairlineDivider(inset: 15)
                        }
                    }
                }
            }
        }
    }

    // MARK: Mounts & Networks & Env (from Container Inspect)

    private func mountsSection(_ mounts: [ContainerInspect.MountEntry]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Mounts")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(mounts.enumerated()), id: \.element.id) { idx, mount in
                        HStack(alignment: .top, spacing: Theme.Spacing.md) {
                            Image(systemName: mount.type == "volume" ? "externaldrive" : "folder")
                                .font(.subheadline)
                                .foregroundStyle(Theme.Color.accent)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mount.destination)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(mount.source)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Pill(text: mount.readOnly ? "RO" : "RW",
                                 tint: mount.readOnly ? Theme.Color.stopped : Theme.Color.running)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        if idx < mounts.count - 1 { HairlineDivider(inset: 14) }
                    }
                }
            }
        }
    }

    private func networksSection(_ networks: [ContainerInspect.NetworkEntry]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Networks")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(networks.enumerated()), id: \.element.id) { idx, net in
                        HStack {
                            Image(systemName: "network")
                                .font(.subheadline)
                                .foregroundStyle(Theme.Color.indigo)
                            Text(net.name)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(net.ipAddress)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        if idx < networks.count - 1 { HairlineDivider(inset: 14) }
                    }
                }
            }
        }
    }

    private func envSection(_ env: [ContainerInspect.EnvEntry]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Environment (\(env.count))") {
                HStack(spacing: 12) {
                    if showEnvSection {
                        Button {
                            showSecrets.toggle()
                        } label: {
                            Label(showSecrets ? "Hide Secrets" : "Reveal",
                                  systemImage: showSecrets ? "eye.slash" : "eye")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Theme.Color.accent)
                    }
                    Button(showEnvSection ? "Collapse" : "Show") {
                        withAnimation(.easeInOut(duration: 0.2)) { showEnvSection.toggle() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }

            if showEnvSection {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(env.enumerated()), id: \.element.id) { idx, entry in
                            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                                Text(entry.key)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                Text(entry.isSensitive && !showSecrets ? "••••••••" : entry.value)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                            if idx < env.count - 1 { HairlineDivider(inset: 14) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Details & Secondary Actions

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Details")
            Card {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    InfoRow(label: "ID", value: String(container.id.prefix(12)), monospaced: true)
                    if let stack = container.stackName {
                        HairlineDivider()
                        InfoRow(label: "Stack", value: stack)
                    }
                    if let policy = model.inspect?.restartPolicy {
                        HairlineDivider()
                        InfoRow(label: "Restart", value: policy, monospaced: true)
                    }
                    if let cmd = model.inspect?.command {
                        HairlineDivider()
                        InfoRow(label: "Command", value: cmd, monospaced: true)
                    }
                    if let dir = model.inspect?.workingDir {
                        HairlineDivider()
                        InfoRow(label: "Workdir", value: dir, monospaced: true)
                    }
                }
            }
        }
    }

    private var secondaryActionsSection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if !appState.isReadOnly && (container.state.isRunning || container.state == .paused) {
                Button {
                    showingRecreate = true
                } label: {
                    Label("Duplicate / Recreate", systemImage: "plus.square.on.square")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)

                HStack(spacing: Theme.Spacing.sm) {
                    Button(role: .destructive) {
                        confirmingAction = .kill
                    } label: {
                        Label("Kill", systemImage: "bolt.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.Color.error)

                    Button(role: .destructive) {
                        confirmingAction = .remove
                    } label: {
                        Label("Remove", systemImage: "trash.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.Color.error)
                }
                .disabled(model.isBusy)
            }
        }
    }

    private var confirmBinding: Binding<Bool> {
        Binding(get: { confirmingAction != nil },
                set: { if !$0 { confirmingAction = nil } })
    }

    private func consumePendingRoute() {
        guard let route = appState.pendingContainerRoute else { return }
        appState.pendingContainerRoute = nil
        switch route {
        case .logs:     navigateToLogs = true
        case .terminal: navigateToTerminal = true
        }
    }

    private func run(_ action: ContainerAction) async {
        guard !appState.isReadOnly else {
            confirmingAction = nil
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        let ok = await model.perform(action, client: client)
        confirmingAction = nil
        if ok && action == .remove {
            if appState.selectedContainer?.id == container.id {
                appState.selectedContainer = nil
            }
            if horizontalSizeClass == .compact {
                dismiss()
            }
        }
    }

    private func runUpdate() async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        model.errorMessage = nil
        await UpdateCoordinator.shared.startContainerUpdate(
            container,
            client: client,
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName
        )
    }
}
