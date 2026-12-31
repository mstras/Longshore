import SwiftUI

@MainActor
@Observable
final class ContainersModel {
    var containers: [DockerContainer] = []
    var perContainerCPU: [String: Double] = [:]
    var isLoading = false
    var errorMessage: String?
    var searchText = ""
    var filter: Filter = .all
    var sortOrder: SortOrder = .status

    var isCheckingUpdates = false
    var statusMessage: String?

    enum Filter: String, CaseIterable, Identifiable {
        case all, running, stopped, updates
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all:     return "All"
            case .running: return "Running"
            case .stopped: return "Stopped"
            case .updates: return "Updates"
            }
        }
    }

    enum SortOrder: String, CaseIterable, Identifiable {
        case status, name, updatesFirst
        var id: String { rawValue }
        var label: String {
            switch self {
            case .status:       return "Status"
            case .name:         return "Name (A–Z)"
            case .updatesFirst: return "Updates First"
            }
        }
    }

    func load(_ client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        do {
            let list = try await client.containers()
            containers = list
            let runningIDs = list.filter { $0.state.isRunning }.map(\.id)
            if let usage = try? await client.hostUsage(running: runningIDs) {
                perContainerCPU = usage.perContainerCPU
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func perform(_ action: ContainerAction, on container: DockerContainer, client: any ContainerBackend) async {
        do {
            try await client.perform(action, on: container.id)
            Haptics.notify(.success)
            statusMessage = "\(container.displayName): \(action.label.lowercased()) sent."
            await load(client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    var runningCount: Int { containers.filter { $0.state.isRunning }.count }
    var stoppedCount: Int { containers.filter { !$0.state.isRunning }.count }
    var updatesAvailableCount: Int { containers.filter(\.updateAvailable).count }

    func count(for f: Filter) -> Int {
        switch f {
        case .all:     return containers.count
        case .running: return runningCount
        case .stopped: return stoppedCount
        case .updates: return updatesAvailableCount
        }
    }

    func checkUpdates(_ client: any ContainerBackend) async {
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        do {
            try await client.checkForUpdates()
            await load(client)
            Haptics.notify(.success)
            statusMessage = updatesAvailableCount == 0
                ? "Everything is up to date."
                : "\(updatesAvailableCount) update\(updatesAvailableCount == 1 ? "" : "s") available."
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    var filtered: [DockerContainer] {
        let matching = containers.filter { c in
            let matchesFilter: Bool
            switch filter {
            case .all:     matchesFilter = true
            case .running: matchesFilter = c.state.isRunning
            case .stopped: matchesFilter = !c.state.isRunning
            case .updates: matchesFilter = c.updateAvailable
            }
            let matchesSearch = searchText.isEmpty ||
                c.displayName.localizedCaseInsensitiveContains(searchText) ||
                c.image.localizedCaseInsensitiveContains(searchText) ||
                (c.stackName?.localizedCaseInsensitiveContains(searchText) ?? false)
            return matchesFilter && matchesSearch
        }

        return matching.sorted { a, b in
            switch sortOrder {
            case .name:
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            case .updatesFirst:
                if a.updateAvailable != b.updateAvailable { return a.updateAvailable }
                if a.state.sortPriority != b.state.sortPriority {
                    return a.state.sortPriority < b.state.sortPriority
                }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            case .status:
                if a.state.sortPriority != b.state.sortPriority {
                    return a.state.sortPriority < b.state.sortPriority
                }
                if a.updateAvailable != b.updateAvailable { return a.updateAvailable }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
        }
    }
}

struct ContainersView: View {
    @Environment(AppState.self) private var appState
    var isEmbeddedInSplit = false

    @State private var model = ContainersModel()
    @State private var isSearchPresented = false
    @State private var showingCreate = false
    @State private var confirmUpdateAll = false
    @State private var containerToRemove: DockerContainer?
    @State private var duplicateTarget: DockerContainer?
    @State private var quickLogsTarget: DockerContainer?
    @State private var quickTerminalTarget: DockerContainer?

    private var serverKey: String {
        appState.isDemoMode ? "demo" : (appState.selectedServerID?.uuidString ?? "")
    }

    private var envKey: String {
        appState.client?.environmentID ?? appState.selectedEnvironmentID
    }

    private var activeUpdateOp: PendingUpdateOperation? {
        UpdateCoordinator.shared.activeOperation(serverID: serverKey, environmentID: envKey)
    }

    private var isUpdating: Bool {
        activeUpdateOp != nil
    }

    var body: some View {
        @Bindable var state = appState
        if isEmbeddedInSplit {
            containerCore
        } else {
            NavigationStack {
                containerCore
                    .navigationDestination(item: $state.selectedContainer) { target in
                        ContainerDetailView(container: target)
                    }
                    .navigationDestination(item: $quickLogsTarget) { target in
                        ContainerLogsView(container: target)
                    }
                    .navigationDestination(item: $quickTerminalTarget) { target in
                        ContainerTerminalView(container: target)
                    }
            }
        }
    }

    private var containerCore: some View {
        ZStack(alignment: .bottomTrailing) {
            contentList
            if !appState.isReadOnly {
                floatingAddButton
            }
        }
        .background(ScreenBackground())
        .navigationTitle("Containers")
        .searchable(
            text: $model.searchText,
            isPresented: $isSearchPresented,
            prompt: "Search containers, images, stacks"
        )
        .toolbar {
            if !isEmbeddedInSplit {
                ToolbarItem(placement: .topBarLeading) {
                    EnvironmentMenu()
                }
                .plainToolbarChrome()
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: Theme.Spacing.md) {
                    if appState.capabilities.contains(.containerUpdates) {
                        Button {
                            Task { await checkUpdates() }
                        } label: {
                            if model.isCheckingUpdates {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(model.isCheckingUpdates || isUpdating)
                        .hoverEffect(.highlight)
                        .accessibilityLabel("Check for image updates")
                    }

                    Menu {
                        Picker("Sort by", selection: $model.sortOrder) {
                            ForEach(availableSortOrders) { order in
                                Text(order.label).tag(order)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Sort containers")
                }
            }
            .plainToolbarChrome()
        }
        .sheet(isPresented: $showingCreate) {
            CreateContainerView { Task { await reload() } }
        }
        .sheet(item: $duplicateTarget) { target in
            CreateContainerView(basedOn: target) { Task { await reload() } }
        }
        .confirmationDialog(
            "Update \(model.updatesAvailableCount) container\(model.updatesAvailableCount == 1 ? "" : "s")?",
            isPresented: $confirmUpdateAll,
            titleVisibility: .visible
        ) {
            Button("Pull & Recreate All") { Task { await runUpdateAll() } }
        } message: {
            Text("Affected containers will briefly restart while new images are applied.")
        }
        .confirmationDialog(
            "Remove \(containerToRemove?.displayName ?? "container")?",
            isPresented: Binding(
                get: { containerToRemove != nil },
                set: { if !$0 { containerToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = containerToRemove {
                Button("Remove Container", role: .destructive) {
                    Task { await act(.remove, target) }
                }
            }
        }
        .toast($model.statusMessage)
        .refreshable { await reload() }
        .task {
            applyRequestedFilter()
            await reload()
        }
        .onChange(of: appState.requestedContainerFilter) { _, _ in
            applyRequestedFilter()
        }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .containers else { return }
            Task { await reload() }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            guard appState.selectedTab == .containers else { return }
            isSearchPresented = true
        }
        .onChange(of: UpdateCoordinator.shared.lastOutcome) { _, outcome in
            guard let outcome, outcome.serverID == serverKey, outcome.environmentID == envKey else { return }
            switch outcome.kind {
            case .succeeded:
                Task {
                    await reload()
                    if model.filter == .updates && model.updatesAvailableCount == 0 {
                        model.filter = .all
                    }
                    model.statusMessage = outcome.message
                }
            case .softPending:
                Task {
                    await reload()
                    model.statusMessage = outcome.message
                }
            case .failed:
                model.errorMessage = outcome.message
            }
        }
    }

    private var contentList: some View {
        List {
            if let error = model.errorMessage {
                ErrorBanner(message: error) { Task { await reload() } }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            filterBar
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if isUpdating {
                updatingProgressBanner
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if appState.isReadOnly {
                HStack {
                    Pill(text: "READ-ONLY", tint: Theme.Color.paused, systemImage: "lock.fill")
                    Text("Changes are disabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if appState.capabilities.contains(.containerUpdates) && model.updatesAvailableCount > 0 && model.filter != .stopped {
                updateAllBanner
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if appState.capabilities.contains(.containerUpdates) && !model.containers.isEmpty && model.filter != .stopped {
                checkUpdatesBanner
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if model.filtered.isEmpty && !model.isLoading {
                EmptyStateView(
                    title: model.containers.isEmpty ? "No Containers" : "No Matches",
                    message: model.containers.isEmpty
                        ? "Tap + to launch your first container."
                        : "Try clearing your search or switching filters.",
                    systemImage: "shippingbox",
                    actionTitle: model.filter != .all ? "Show All" : nil,
                    action: model.filter != .all ? { model.filter = .all } : nil
                )
                .frame(minHeight: 280)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(model.filtered) { container in
                    let isSelected = isEmbeddedInSplit && appState.selectedContainer?.id == container.id
                    Button {
                        if isEmbeddedInSplit { Haptics.selection() }
                        appState.selectedContainer = container
                    } label: {
                        Card(
                            padding: 14,
                            background: isSelected ? Theme.Color.accentSoft : Theme.Color.surface,
                            border: isSelected ? Theme.Color.accentBorder : Theme.Color.border
                        ) {
                            CompactContainerRow(
                                container: container,
                                cpuPercent: model.perContainerCPU[container.id]
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .pointerHover()
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if !appState.isReadOnly {
                            if !container.state.isRunning {
                                Button {
                                    Task { await act(.start, container) }
                                } label: { Label("Start", systemImage: "play.fill") }
                                .tint(Theme.Color.running)
                            }
                            if appState.capabilities.contains(.containerUpdates) && container.updateAvailable {
                                Button {
                                    Task { await runUpdate(container) }
                                } label: { Label("Update", systemImage: "arrow.up.circle.fill") }
                                .tint(Theme.Color.accent)
                                .disabled(isUpdating)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !appState.isReadOnly {
                            if container.state.isRunning {
                                Button(role: .destructive) {
                                    Task { await act(.stop, container) }
                                } label: { Label("Stop", systemImage: "stop.fill") }
                                Button {
                                    Task { await act(.restart, container) }
                                } label: { Label("Restart", systemImage: "arrow.clockwise") }
                                .tint(Theme.Color.paused)
                            } else {
                                Button(role: .destructive) {
                                    containerToRemove = container
                                } label: { Label("Remove", systemImage: "trash") }
                            }
                        }
                    }
                    .contextMenu {
                        if appState.capabilities.contains(.logs) {
                            Button {
                                if isEmbeddedInSplit {
                                    appState.selectedContainer = container
                                    appState.pendingContainerRoute = .logs
                                } else {
                                    quickLogsTarget = container
                                }
                            } label: {
                                Label("View Logs", systemImage: "doc.plaintext")
                            }
                        }
                        if container.state.isRunning && appState.capabilities.contains(.exec) {
                            Button {
                                if isEmbeddedInSplit {
                                    appState.selectedContainer = container
                                    appState.pendingContainerRoute = .terminal
                                } else {
                                    quickTerminalTarget = container
                                }
                            } label: {
                                Label("Open Terminal", systemImage: "terminal")
                            }
                        }
                        if !appState.isReadOnly {
                            if container.state.isRunning {
                                Divider()
                                Button { Task { await act(.restart, container) } } label: {
                                    Label("Restart", systemImage: "arrow.clockwise")
                                }
                                Button { Task { await act(.pause, container) } } label: {
                                    Label("Pause", systemImage: "pause.fill")
                                }
                                Button(role: .destructive) { Task { await act(.stop, container) } } label: {
                                    Label("Stop", systemImage: "stop.fill")
                                }
                            } else {
                                Divider()
                                Button { Task { await act(.start, container) } } label: {
                                    Label("Start", systemImage: "play.fill")
                                }
                            }
                            if appState.capabilities.contains(.containerUpdates) && container.updateAvailable {
                                Button { Task { await runUpdate(container) } } label: {
                                    Label("Update Image", systemImage: "arrow.up.circle")
                                }
                                .disabled(isUpdating)
                            }
                            Divider()
                            Button { duplicateTarget = container } label: {
                                Label("Duplicate / Recreate", systemImage: "plus.square.on.square")
                            }
                            Button(role: .destructive) { containerToRemove = container } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                }

                // Bottom breathing room for the floating action button
                Color.clear
                    .frame(height: 76)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ContainersModel.Filter.allCases) { f in
                    if f != .updates || (appState.capabilities.contains(.containerUpdates) && model.updatesAvailableCount > 0) {
                        FilterChip(
                            title: f.label,
                            count: model.count(for: f),
                            isSelected: model.filter == f
                        ) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                model.filter = f
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var checkUpdatesBanner: some View {
        Button {
            Haptics.impact(.light)
            Task { await checkUpdates() }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                if model.isCheckingUpdates {
                    ProgressView().controlSize(.small)
                        .frame(width: 24)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.title3)
                        .foregroundStyle(Theme.Color.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isCheckingUpdates ? "Checking for updates…" : "Check for Updates")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Compare running containers against their registries.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.isCheckingUpdates {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(Theme.Spacing.md)
            .background(Theme.Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(Theme.Color.border, lineWidth: 1)
            )
        }
        .buttonStyle(ScalePressButtonStyle())
        .pointerHover()
        .disabled(model.isCheckingUpdates)
    }

    private var updatingProgressBanner: some View {
        let title: String = {
            if let op = activeUpdateOp {
                return "Updating \(op.targetTitle)…"
            }
            return "Updating containers…"
        }()
        let detail = UpdateCoordinator.shared.statusDetail(serverID: serverKey, environmentID: envKey)
            ?? "Pulling latest images and recreating containers."
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.md) {
                ProgressView().controlSize(.small)
                    .tint(Theme.Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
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

    private var updateAllBanner: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.Color.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.updatesAvailableCount) update\(model.updatesAvailableCount == 1 ? "" : "s") available")
                    .font(.subheadline.weight(.semibold))
                Text("Pull the latest images and recreate.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Haptics.impact(.medium)
                confirmUpdateAll = true
            } label: {
                if isUpdating {
                    ProgressView()
                } else {
                    Text("Update all")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.Color.accentInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Theme.Color.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .buttonStyle(ScalePressButtonStyle())
            .disabled(isUpdating)
        }
        .padding(Theme.Spacing.md)
        .background(Theme.Color.accentSoft)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.accentBorder, lineWidth: 1)
        )
    }

    private var floatingAddButton: some View {
        Button {
            Haptics.impact(.medium)
            showingCreate = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.Color.accentInk)
                .frame(width: 54, height: 54)
                .background(Theme.Color.accent)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Theme.Color.accent.opacity(0.42), radius: 14, y: 6)
        }
        .buttonStyle(ScalePressButtonStyle())
        .hoverEffect(.lift)
        .padding(.trailing, 20)
        .padding(.bottom, 16)
        .accessibilityLabel("Create new container")
    }

    private var availableSortOrders: [ContainersModel.SortOrder] {
        if appState.capabilities.contains(.containerUpdates) {
            return ContainersModel.SortOrder.allCases
        }
        return ContainersModel.SortOrder.allCases.filter { $0 != .updatesFirst }
    }

    private func applyRequestedFilter() {
        guard let req = appState.requestedContainerFilter,
              let parsed = ContainersModel.Filter(rawValue: req) else { return }
        model.filter = parsed
        appState.requestedContainerFilter = nil
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
        if let selected = appState.selectedContainer,
           let refreshed = model.containers.first(where: { $0.id == selected.id }) {
            appState.selectedContainer = refreshed
        }
    }

    private func checkUpdates() async {
        guard let client = appState.client else { return }
        await model.checkUpdates(client)
    }

    private func runUpdate(_ container: DockerContainer) async {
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

    private func runUpdateAll() async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        model.errorMessage = nil
        let targets = model.containers.filter(\.updateAvailable)
        await UpdateCoordinator.shared.startBatchUpdate(
            targets: targets,
            client: client,
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName
        )
    }

    private func syncSelectedContainer() {
        if let selected = appState.selectedContainer,
           let refreshed = model.containers.first(where: { $0.id == selected.id }) {
            appState.selectedContainer = refreshed
        }
    }

    private func act(_ action: ContainerAction, _ container: DockerContainer) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.perform(action, on: container, client: client)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return ContainersView().environment(state)
}
