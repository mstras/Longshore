import SwiftUI

// MARK: - Volumes

struct VolumesView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var volumes: [DockerVolume] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var error: String?
    @State private var toastMessage: String?
    @State private var isLoading = false
    @State private var confirmPrune = false
    @State private var volumeToDelete: DockerVolume?

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    private var filtered: [DockerVolume] {
        guard !searchText.isEmpty else { return volumes }
        return volumes.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.mountpoint?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        Group {
            if isRegularWidth {
                regularGrid
            } else {
                compactList
            }
        }
        .background(ScreenBackground())
        .navigationTitle("Volumes")
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            prompt: "Search volumes"
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !volumes.isEmpty && !appState.isReadOnly {
                    Button {
                        confirmPrune = true
                    } label: {
                        Image(systemName: "trash.slash")
                    }
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Prune unused volumes")
                }
            }
            .plainToolbarChrome()
        }
        .confirmationDialog("Prune unused volumes?", isPresented: $confirmPrune, titleVisibility: .visible) {
            Button("Prune Unused", role: .destructive) { Task { await prune() } }
        } message: {
            Text("Permanently removes local volumes not currently attached to any container.")
        }
        .confirmationDialog(
            "Delete volume \(volumeToDelete?.name ?? "")?",
            isPresented: Binding(get: { volumeToDelete != nil }, set: { if !$0 { volumeToDelete = nil } }),
            titleVisibility: .visible
        ) {
            if let vol = volumeToDelete {
                Button("Delete Volume", role: .destructive) { Task { await remove(vol) } }
            }
        }
        .toast($toastMessage)
        .overlay { if isLoading && volumes.isEmpty { ProgressView() } }
        .refreshable { await reload() }
        .task { await reload() }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .volumes else { return }
            Task { await reload() }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            guard appState.selectedTab == .volumes else { return }
            isSearchPresented = true
        }
    }

    private var regularGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if let error {
                    ErrorBanner(message: error) { Task { await reload() } }
                }
                if filtered.isEmpty && !isLoading {
                    EmptyStateView(
                        title: volumes.isEmpty ? "No Volumes" : "No Matches",
                        message: volumes.isEmpty ? "No Docker volumes found." : "Try a different search.",
                        systemImage: "externaldrive"
                    )
                    .frame(minHeight: 280)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.Spacing.md)],
                        spacing: Theme.Spacing.md
                    ) {
                        ForEach(filtered) { volume in
                            volumeCard(volume)
                                .pointerHover()
                                .contextMenu {
                                    if !appState.isReadOnly {
                                        Button(role: .destructive) {
                                            volumeToDelete = volume
                                        } label: {
                                            Label("Delete Volume", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .padding(.vertical, Theme.Spacing.md)
            .readableWidth(Theme.Layout.dashboardMaxWidth)
        }
    }

    private var compactList: some View {
        List {
            if let error {
                ErrorBanner(message: error) { Task { await reload() } }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if filtered.isEmpty && !isLoading {
                EmptyStateView(
                    title: volumes.isEmpty ? "No Volumes" : "No Matches",
                    message: volumes.isEmpty ? "No Docker volumes found." : "Try a different search.",
                    systemImage: "externaldrive"
                )
                .frame(minHeight: 240)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(filtered) { volume in
                    volumeCard(volume)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            if !appState.isReadOnly {
                                Button(role: .destructive) {
                                    volumeToDelete = volume
                                } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func volumeCard(_ volume: DockerVolume) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: "externaldrive.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.Color.accent)
                    Text(volume.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    if let driver = volume.driver {
                        Pill(text: driver, tint: Theme.Color.stopped)
                    }
                }
                if let mount = volume.mountpoint {
                    Text(mount)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        isLoading = true
        error = nil
        do { volumes = try await client.volumes() }
        catch { self.error = error.localizedDescription }
        isLoading = false
    }

    private func remove(_ volume: DockerVolume) async {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        do {
            try await client.removeVolume(name: volume.name)
            Haptics.notify(.success)
            volumes.removeAll { $0.id == volume.id }
            toastMessage = "Removed \(volume.name)"
        } catch {
            Haptics.notify(.error)
            self.error = error.localizedDescription
        }
    }

    private func prune() async {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        do {
            let summary = try await client.pruneVolumes()
            Haptics.notify(.success)
            toastMessage = summary.reclaimedBytes > 0
                ? "Reclaimed \(Format.bytes(summary.reclaimedBytes))."
                : "Unused volumes pruned."
            await reload()
        } catch {
            Haptics.notify(.error)
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Networks

struct NetworksView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var networks: [DockerNetwork] = []
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var error: String?
    @State private var toastMessage: String?
    @State private var isLoading = false
    @State private var networkToDelete: DockerNetwork?

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    private var filtered: [DockerNetwork] {
        guard !searchText.isEmpty else { return networks }
        return networks.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.driver?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        Group {
            if isRegularWidth {
                regularGrid
            } else {
                compactList
            }
        }
        .background(ScreenBackground())
        .navigationTitle("Networks")
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            prompt: "Search networks"
        )
        .confirmationDialog(
            "Delete network \(networkToDelete?.name ?? "")?",
            isPresented: Binding(get: { networkToDelete != nil }, set: { if !$0 { networkToDelete = nil } }),
            titleVisibility: .visible
        ) {
            if let net = networkToDelete {
                Button("Delete Network", role: .destructive) { Task { await remove(net) } }
            }
        }
        .toast($toastMessage)
        .overlay { if isLoading && networks.isEmpty { ProgressView() } }
        .refreshable { await reload() }
        .task { await reload() }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .networks else { return }
            Task { await reload() }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            guard appState.selectedTab == .networks else { return }
            isSearchPresented = true
        }
    }

    private var regularGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if let error {
                    ErrorBanner(message: error) { Task { await reload() } }
                }
                if filtered.isEmpty && !isLoading {
                    EmptyStateView(
                        title: networks.isEmpty ? "No Networks" : "No Matches",
                        message: networks.isEmpty ? "No Docker networks found." : "Try a different search.",
                        systemImage: "network"
                    )
                    .frame(minHeight: 280)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.Spacing.md)],
                        spacing: Theme.Spacing.md
                    ) {
                        ForEach(filtered) { network in
                            networkCard(network)
                                .pointerHover()
                                .contextMenu {
                                    if !network.isBuiltIn && !appState.isReadOnly {
                                        Button(role: .destructive) {
                                            networkToDelete = network
                                        } label: {
                                            Label("Delete Network", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .padding(.vertical, Theme.Spacing.md)
            .readableWidth(Theme.Layout.dashboardMaxWidth)
        }
    }

    private var compactList: some View {
        List {
            if let error {
                ErrorBanner(message: error) { Task { await reload() } }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if filtered.isEmpty && !isLoading {
                EmptyStateView(
                    title: networks.isEmpty ? "No Networks" : "No Matches",
                    message: networks.isEmpty ? "No Docker networks found." : "Try a different search.",
                    systemImage: "network"
                )
                .frame(minHeight: 240)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(filtered) { network in
                    networkCard(network)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            if !network.isBuiltIn && !appState.isReadOnly {
                                Button(role: .destructive) {
                                    networkToDelete = network
                                } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func networkCard(_ network: DockerNetwork) -> some View {
        Card(padding: 14) {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: "network")
                    .font(.body)
                    .foregroundStyle(Theme.Color.indigo)
                    .frame(width: 34, height: 34)
                    .background(Theme.Color.indigo.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(network.name)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        Text("\(network.driver ?? "—") · \(network.scope ?? "—")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let subnet = network.subnet {
                            Text(subnet)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                Spacer()
                if network.isBuiltIn {
                    Pill(text: "System", tint: Theme.Color.stopped)
                }
            }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        isLoading = true
        error = nil
        do { networks = try await client.networks() }
        catch { self.error = error.localizedDescription }
        isLoading = false
    }

    private func remove(_ network: DockerNetwork) async {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        do {
            try await client.removeNetwork(id: network.id)
            Haptics.notify(.success)
            networks.removeAll { $0.id == network.id }
            toastMessage = "Removed \(network.name)"
        } catch {
            Haptics.notify(.error)
            self.error = error.localizedDescription
        }
    }
}
