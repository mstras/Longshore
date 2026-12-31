import SwiftUI
import Observation

// MARK: - Unified Navigation Sections

/// Single source of truth for both the compact iPhone `TabView` and the
/// regular-width iPad `NavigationSplitView` sidebar.
enum AppTab: Int, Hashable, CaseIterable, Identifiable {
    case overview
    case fleet
    case containers
    case stacks
    case images
    case more
    case volumes
    case networks
    case servers
    case settings

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .overview:   return "Overview"
        case .fleet:      return "Fleet"
        case .containers: return "Containers"
        case .stacks:     return "Stacks"
        case .images:     return "Images"
        case .more:       return "More"
        case .volumes:    return "Volumes"
        case .networks:   return "Networks"
        case .servers:    return "Servers"
        case .settings:   return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .overview:   return "square.grid.2x2.fill"
        case .fleet:      return "rectangle.3.group.fill"
        case .containers: return "shippingbox.fill"
        case .stacks:     return "square.stack.3d.up.fill"
        case .images:     return "opticaldisc.fill"
        case .more:       return "ellipsis.circle.fill"
        case .volumes:    return "externaldrive.fill"
        case .networks:   return "network"
        case .servers:    return "server.rack"
        case .settings:   return "gearshape.fill"
        }
    }

    /// Sections that present a 3-column split (sidebar → item list → item detail)
    /// on regular width.
    var usesThreeColumnLayout: Bool {
        switch self {
        case .containers, .stacks, .images: return true
        default:                            return false
        }
    }

    func isAvailable(in capabilities: BackendCapabilities) -> Bool {
        switch self {
        case .fleet:  return capabilities.contains(.multiHost)
        case .stacks: return capabilities.contains(.stacksRead)
        default:      return true
        }
    }

    static func compactTabs(for capabilities: BackendCapabilities) -> [AppTab] {
        [.overview, .containers, .stacks, .images, .more]
            .filter { $0.isAvailable(in: capabilities) }
    }

    static func sidebarPrimarySections(
        for capabilities: BackendCapabilities,
        includeFleet: Bool = false
    ) -> [AppTab] {
        let base: [AppTab] = includeFleet
            ? [.overview, .fleet, .containers, .stacks, .images]
            : [.overview, .containers, .stacks, .images]
        return base.filter { $0.isAvailable(in: capabilities) }
    }

    static var sidebarResourceSections: [AppTab] {
        [.volumes, .networks]
    }

    static var sidebarBottomSections: [AppTab] {
        [.servers, .settings]
    }

    /// Maps the current selection safely when switching between compact `TabView`
    /// and regular-width sidebar shells, or when backend capabilities change.
    func normalized(forCompact: Bool, capabilities: BackendCapabilities) -> AppTab {
        guard isAvailable(in: capabilities) else { return .overview }
        if forCompact {
            switch self {
            case .fleet:                                   return .overview
            case .volumes, .networks, .servers, .settings: return .more
            default:                                       return self
            }
        } else {
            return self == .more ? .settings : self
        }
    }

    @MainActor
    @ViewBuilder
    func destinationView() -> some View {
        switch self {
        case .overview:   DashboardView()
        case .fleet:      FleetDashboardView()
        case .containers: ContainersView()
        case .stacks:     StacksView()
        case .images:     ImagesView()
        case .more:       MoreView()
        case .volumes:    NavigationStack { VolumesView() }
        case .networks:   NavigationStack { NetworksView() }
        case .servers:    NavigationStack { ServerListView() }
        case .settings:   MoreView(mode: .settingsOnly)
        }
    }
}

enum ContainerRoute: Hashable {
    case logs
    case terminal
}

/// Central, observable app state. Owns the configured servers, the current
/// selection, navigation shortcuts, and the live `ContainerBackend`.
@MainActor
@Observable
final class AppState {
    static let readOnlyKey = "longshore.security.readOnly"
    static let readOnlyMessage = "Read-only mode is on."

    var isReadOnly: Bool = UserDefaults.standard.bool(forKey: AppState.readOnlyKey) {
        didSet {
            UserDefaults.standard.set(isReadOnly, forKey: AppState.readOnlyKey)
        }
    }

    var servers: [Server] = []
    var selectedServerID: UUID?
    private(set) var client: (any ContainerBackend)?

    var capabilities: BackendCapabilities { client?.capabilities ?? .dockhand }

    var isDemoMode = false
    var selectedTab: AppTab = .overview
    var showingFleet = false
    /// Optional preset consumed by `ContainersView` when jumping from Dashboard KPIs.
    var requestedContainerFilter: String?

    var canShowFleet: Bool {
        capabilities.contains(.multiHost) && (client?.supportsDashboardStatsStream == true)
    }

    /// Shared detail selections so state survives compact ↔ regular shell swaps.
    var selectedContainer: DockerContainer?
    var selectedStack: ComposeStack?
    var selectedImage: DockerImage?
    var pendingContainerRoute: ContainerRoute?

    /// Tracked by `AdaptiveRootView` so keyboard shortcuts normalize targets accurately.
    var isCompactWidth = false

    /// Monotonic counters incremented by hardware keyboard commands (⌘R, ⌘F).
    var refreshTrigger = 0
    var searchFocusTrigger = 0

    /// Hawser/environment list for the active server. Loaded on connect; drives the switcher.
    var environments: [DockerEnvironment] = []
    private var demoEnvironmentID = "1"

    var selectedServer: Server? {
        servers.first { $0.id == selectedServerID }
    }

    var hasActiveConnection: Bool { client != nil }

    var selectedEnvironmentID: String {
        isDemoMode ? demoEnvironmentID : (selectedServer?.selectedEnvironmentID ?? "")
    }

    var currentEnvironment: DockerEnvironment? {
        environments.first { $0.id == selectedEnvironmentID } ?? environments.first
    }

    var currentEnvironmentName: String {
        currentEnvironment?.name ?? "Default"
    }

    var activeServerTitle: String {
        isDemoMode ? SampleData.server.name : (selectedServer?.name ?? "Longshore")
    }

    init() {
        servers = ServerStore.load()
        selectedServerID = ServerStore.loadSelectedID() ?? servers.first?.id
        rebuildClient()
    }

    // MARK: Navigation helpers

    func openContainers(filter: String? = nil) {
        requestedContainerFilter = filter
        selectedTab = .containers
    }

    func openFleet() {
        guard canShowFleet else { return }
        if isCompactWidth {
            showingFleet = true
        } else {
            selectedTab = .fleet
        }
    }

    func openEnvironment(_ envID: String, on serverID: UUID? = nil) {
        showingFleet = false
        if let serverID, !isDemoMode, selectedServerID != serverID {
            if let idx = servers.firstIndex(where: { $0.id == serverID }) {
                servers[idx].selectedEnvironmentID = envID
                persist()
            }
            select(serverID)
        } else {
            selectEnvironment(envID)
        }
        selectedTab = .overview
    }

    func selectTab(_ tab: AppTab) {
        selectedTab = tab.normalized(forCompact: isCompactWidth, capabilities: capabilities)
    }

    func triggerRefresh() {
        refreshTrigger &+= 1
    }

    func triggerSearchFocus() {
        searchFocusTrigger &+= 1
    }

    func clearDetailSelections() {
        selectedContainer = nil
        selectedStack = nil
        selectedImage = nil
        pendingContainerRoute = nil
    }

    // MARK: Backend factory

    static func makeBackend(
        for server: Server,
        demo: Bool = false,
        secretOverride: String? = nil,
        clientIdentityDataOverride: Data? = nil
    ) -> any ContainerBackend {
        switch server.backendKind {
        case .dockhand:
            return APIClient(server: server, demo: demo, secretOverride: secretOverride)
        case .portainer:
            return PortainerBackend(server: server, demo: demo, secretOverride: secretOverride)
        case .dockerEngine:
            return DockerEngineBackend(
                server: server,
                demo: demo,
                secretOverride: secretOverride,
                clientIdentityDataOverride: clientIdentityDataOverride
            )
        }
    }

    // MARK: Server management

    func addServer(_ server: Server, secret: String, clientIdentityData: Data? = nil) {
        var clean = server
        clean.urlString = Server.normalizedURLString(server.urlString)
        servers.append(clean)
        KeychainStore.setSecret(secret, for: clean.id)
        if clean.authMethod == .clientCertificate {
            KeychainStore.setClientIdentityData(clientIdentityData, for: clean.id)
        } else {
            KeychainStore.deleteClientIdentityData(for: clean.id)
        }
        persist()
        select(clean.id)
    }

    func updateServer(_ server: Server, secret: String?, clientIdentityData: Data? = nil) {
        guard let idx = servers.firstIndex(where: { $0.id == server.id }) else { return }
        var clean = server
        clean.urlString = Server.normalizedURLString(server.urlString)
        servers[idx] = clean
        if let secret { KeychainStore.setSecret(secret, for: clean.id) }
        if clean.authMethod == .clientCertificate {
            if let clientIdentityData {
                KeychainStore.setClientIdentityData(clientIdentityData, for: clean.id)
            }
        } else {
            KeychainStore.deleteClientIdentityData(for: clean.id)
        }
        persist()
        if selectedServerID == clean.id { rebuildClient() }
    }

    func deleteServer(_ id: UUID) {
        if let server = servers.first(where: { $0.id == id }) {
            Task.detached { try? await AppState.makeBackend(for: server).logout() }
            CookieCleaner.clear(for: server)
        }
        KeychainStore.deleteSecret(for: id)
        KeychainStore.deleteClientIdentityData(for: id)
        servers.removeAll { $0.id == id }
        if selectedServerID == id { selectedServerID = servers.first?.id }
        persist()
        rebuildClient()
    }

    func select(_ id: UUID?) {
        selectedServerID = id
        isDemoMode = false
        showingFleet = false
        environments = []
        clearDetailSelections()
        ServerStore.saveSelectedID(id)
        rebuildClient()
        if !canShowFleet && selectedTab == .fleet {
            selectedTab = .overview
        }
    }

    // MARK: Environments (Hawser hosts)

    func loadEnvironments() async {
        guard let client else { return }
        let list = (try? await client.environments()) ?? []
        environments = list
        guard !list.isEmpty else { return }
        if isDemoMode {
            if demoEnvironmentID.isEmpty || !list.map(\.id).contains(demoEnvironmentID) {
                demoEnvironmentID = list.first?.id ?? "1"
                rebuildClient()
            }
            return
        }
        guard var server = selectedServer else { return }
        let ids = list.map(\.id)
        if server.selectedEnvironmentID.isEmpty || !ids.contains(server.selectedEnvironmentID) {
            server.selectedEnvironmentID = ids.first ?? ""
            updateServer(server, secret: nil)
        }
    }

    func selectEnvironment(_ id: String) {
        Haptics.selection()
        if isDemoMode {
            guard demoEnvironmentID != id else { return }
            demoEnvironmentID = id
            clearDetailSelections()
            rebuildClient()
            return
        }
        guard var server = selectedServer, server.selectedEnvironmentID != id else { return }
        server.selectedEnvironmentID = id
        clearDetailSelections()
        updateServer(server, secret: nil)
    }

    func enterDemoMode() {
        isDemoMode = true
        environments = SampleData.environments
        demoEnvironmentID = SampleData.environments.first?.id ?? "1"
        clearDetailSelections()
        rebuildClient()
    }

    func exitDemoMode() {
        isDemoMode = false
        showingFleet = false
        environments = []
        clearDetailSelections()
        rebuildClient()
        if !canShowFleet && selectedTab == .fleet {
            selectedTab = .overview
        }
    }

    // MARK: Internals

    private func rebuildClient() {
        if isDemoMode {
            var demoServer = SampleData.server
            demoServer.selectedEnvironmentID = demoEnvironmentID
            client = Self.makeBackend(for: demoServer, demo: true)
        } else if let server = selectedServer {
            client = Self.makeBackend(for: server)
        } else {
            client = nil
        }
    }

    private func persist() {
        ServerStore.save(servers)
        ServerStore.saveSelectedID(selectedServerID)
    }
}

/// Removes persisted session cookies for a given server's host from the shared
/// cookie store, using strict domain-boundary matching.
enum CookieCleaner {
    static func clear(for server: Server) {
        guard let host = server.baseURL?.host?.lowercased() else { return }
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] {
            let rawDomain = cookie.domain.lowercased()
            let domain = rawDomain.hasPrefix(".") ? String(rawDomain.dropFirst()) : rawDomain
            if host == domain || host.hasSuffix("." + domain) {
                storage.deleteCookie(cookie)
            }
        }
    }
}
