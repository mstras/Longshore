import SwiftUI

// MARK: - Adaptive Root Shell

/// Switches live between the compact iPhone `TabView` and the regular-width
/// iPad `NavigationSplitView` sidebar shell based strictly on
/// `@Environment(\.horizontalSizeClass)`.
struct AdaptiveRootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                MainTabView()
            } else {
                SidebarRootView()
            }
        }
        // Re-create navigation content when the active server OR environment changes,
        // preserving the reload behavior across both compact and regular shells.
        .id(rebuildKey)
        .onAppear { syncSizeClass(horizontalSizeClass) }
        .onChange(of: horizontalSizeClass) { _, newValue in
            syncSizeClass(newValue)
        }
    }

    private var rebuildKey: String {
        "\(appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none"))-\(appState.selectedEnvironmentID)"
    }

    private func syncSizeClass(_ sizeClass: UserInterfaceSizeClass?) {
        let isCompact = sizeClass == .compact
        appState.isCompactWidth = isCompact
        let normalized = appState.selectedTab.normalized(
            forCompact: isCompact,
            capabilities: appState.capabilities
        )
        if normalized != appState.selectedTab {
            appState.selectedTab = normalized
        }
    }
}

// MARK: - Regular-Width Sidebar Shell

/// Adaptive iPad shell:
/// - **3-column** (`sidebar → list → detail`) for Containers, Stacks, and Images.
/// - **2-column** (`sidebar → content`) for Overview, Volumes, Networks, Servers, and Settings.
struct SidebarRootView: View {
    @Environment(AppState.self) private var appState
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var sidebarSelection: Binding<AppTab?> {
        Binding(
            get: { appState.selectedTab },
            set: { newValue in
                guard let newValue else { return }
                let normalized = newValue.normalized(
                    forCompact: false,
                    capabilities: appState.capabilities
                )
                if normalized != appState.selectedTab {
                    appState.selectedTab = normalized
                }
            }
        )
    }

    var body: some View {
        Group {
            if appState.selectedTab.usesThreeColumnLayout {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarContent
                        .navigationSplitViewColumnWidth(min: 220, ideal: 255, max: 300)
                } content: {
                    middleListColumn
                        .navigationSplitViewColumnWidth(min: 310, ideal: 370, max: 460)
                } detail: {
                    trailingDetailColumn
                }
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarContent
                        .navigationSplitViewColumnWidth(min: 220, ideal: 255, max: 300)
                } detail: {
                    appState.selectedTab.destinationView()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: Sidebar Column

    private var sidebarContent: some View {
        List(selection: sidebarSelection) {
            Section {
                serverSwitcherRow
                if !appState.environments.isEmpty {
                    environmentSwitcherRow
                        .listRowBackground(Color.clear)
                }
                if appState.isReadOnly {
                    HStack {
                        Pill(text: "READ-ONLY", tint: Theme.Color.paused, systemImage: "lock.fill")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                ForEach(AppTab.sidebarPrimarySections(for: appState.capabilities, includeFleet: appState.canShowFleet)) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                        .hoverEffect(.highlight)
                }
            }

            Section("Resources") {
                ForEach(AppTab.sidebarResourceSections) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                        .hoverEffect(.highlight)
                }
            }

            Section("System") {
                ForEach(AppTab.sidebarBottomSections) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                        .hoverEffect(.highlight)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Longshore")
    }

    private var serverSwitcherRow: some View {
        let iconTint = appState.isDemoMode
            ? Theme.Color.accent
            : (appState.selectedServer?.backendKind.tint ?? Theme.Color.accent)
        let iconSymbol = appState.isDemoMode
            ? "sparkles"
            : (appState.selectedServer?.backendKind.symbol ?? "server.rack")

        return Menu {
            if !appState.servers.isEmpty {
                Section("Servers") {
                    ForEach(appState.servers) { server in
                        Button {
                            Haptics.selection()
                            appState.select(server.id)
                        } label: {
                            Label(
                                server.name,
                                systemImage: (server.id == appState.selectedServerID && !appState.isDemoMode)
                                    ? "checkmark"
                                    : server.backendKind.symbol
                            )
                        }
                    }
                }
            }

            Section {
                if appState.isDemoMode {
                    if let firstID = appState.servers.first?.id {
                        Button("Exit Demo Mode", systemImage: "xmark.circle") {
                            appState.select(firstID)
                        }
                    }
                } else {
                    Button("Explore Demo Mode", systemImage: "sparkles") {
                        Haptics.impact(.light)
                        appState.enterDemoMode()
                    }
                }
                Button("Manage Servers…", systemImage: "slider.horizontal.3") {
                    appState.selectedTab = .servers
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(iconTint.opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: iconSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(iconTint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.activeServerTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(appState.isDemoMode ? "Demo Mode" : (appState.selectedServer?.displayHost ?? "Not connected"))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
        .pointerHover(cornerRadius: Theme.Radius.sm)
    }

    @ViewBuilder
    private var environmentSwitcherRow: some View {
        let online = appState.currentEnvironment?.isOnline ?? true
        if appState.canShowFleet || (appState.capabilities.contains(.multiHost) && appState.environments.count > 1) {
            Menu {
                if appState.canShowFleet {
                    Section {
                        Button {
                            appState.openFleet()
                        } label: {
                            Label("View All Environments", systemImage: "rectangle.3.group")
                        }
                    }
                }
                Section("Docker Hosts") {
                    ForEach(appState.environments) { env in
                        Button {
                            appState.selectEnvironment(env.id)
                        } label: {
                            Label(
                                environmentTitle(env),
                                systemImage: env.id == appState.selectedEnvironmentID
                                    ? "checkmark"
                                    : (env.isOnline ? "circle.fill" : "circle")
                            )
                        }
                    }
                }
            } label: {
                environmentLabel(online: online, showChevron: true)
            }
            .pointerHover(cornerRadius: Theme.Radius.sm)
        } else {
            environmentLabel(online: online, showChevron: false)
        }
    }

    private func environmentLabel(online: Bool, showChevron: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(online ? Theme.Color.running : Theme.Color.stopped)
                .frame(width: 7, height: 7)
            Text(appState.currentEnvironmentName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.Color.accent)
                .lineLimit(1)
            Spacer(minLength: 4)
            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.Color.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.Color.accent.opacity(0.16))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.Color.accentBorder, lineWidth: 1))
    }

    private func environmentTitle(_ env: DockerEnvironment) -> String {
        if let n = env.runningContainers {
            let suffix = env.isLocal ? "" : " · \(env.typeLabel)"
            return "\(env.name)\(suffix) (\(n) running)"
        }
        return env.name
    }

    // MARK: 3-Column Content & Detail

    @ViewBuilder
    private var middleListColumn: some View {
        switch appState.selectedTab {
        case .containers:
            ContainersView(isEmbeddedInSplit: true)
        case .stacks:
            StacksView(isEmbeddedInSplit: true)
        case .images:
            ImagesView(isEmbeddedInSplit: true)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingDetailColumn: some View {
        switch appState.selectedTab {
        case .containers:
            NavigationStack {
                if let selected = appState.selectedContainer {
                    ContainerDetailView(container: selected)
                        .id(selected.id)
                } else {
                    EmptyStateView(
                        title: "Select a Container",
                        message: "Choose a container from the list to inspect stats, logs, and terminal.",
                        systemImage: "shippingbox"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ScreenBackground())
                }
            }
        case .stacks:
            NavigationStack {
                if let selected = appState.selectedStack {
                    StackDetailView(stack: selected)
                        .id(selected.id)
                } else {
                    EmptyStateView(
                        title: "Select a Stack",
                        message: "Choose a Compose stack to view services and compose.yaml.",
                        systemImage: "square.stack.3d.up"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ScreenBackground())
                }
            }
        case .images:
            NavigationStack {
                if let selected = appState.selectedImage {
                    ImageDetailView(image: selected)
                        .id(selected.id)
                } else {
                    EmptyStateView(
                        title: "Select an Image",
                        message: "Choose an image from the list to inspect details and usage.",
                        systemImage: "opticaldisc"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ScreenBackground())
                }
            }
        default:
            EmptyView()
        }
    }
}
