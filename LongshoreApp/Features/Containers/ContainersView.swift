import SwiftUI

@MainActor
@Observable
final class ContainersModel {
    var containers: [DockerContainer] = []
    var isLoading = false
    var errorMessage: String?
    var searchText = ""
    var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all, running, stopped
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }

    func load(_ client: APIClient) async {
        isLoading = true
        errorMessage = nil
        do { containers = try await client.containers() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    func perform(_ action: ContainerAction, on container: DockerContainer, client: APIClient) async {
        do {
            try await client.perform(action, on: container.id)
            await load(client)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var isCheckingUpdates = false
    var isUpdating = false
    var statusMessage: String?

    var updatesAvailableCount: Int { containers.filter { $0.updateAvailable }.count }

    func checkUpdates(_ client: APIClient) async {
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        do {
            try await client.checkForUpdates()
            await load(client)
            statusMessage = updatesAvailableCount == 0
                ? "Everything is up to date."
                : "\(updatesAvailableCount) update\(updatesAvailableCount == 1 ? "" : "s") available."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func update(_ container: DockerContainer, client: APIClient) async {
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await client.updateContainer(id: container.id)
            await load(client)
            statusMessage = "\(container.displayName) updated."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateAll(_ client: APIClient) async {
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await client.updateAllContainers()
            await load(client)
            statusMessage = "Containers updated."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var filtered: [DockerContainer] {
        containers.filter { c in
            let matchesFilter: Bool
            switch filter {
            case .all:     matchesFilter = true
            case .running: matchesFilter = c.state.isRunning
            case .stopped: matchesFilter = !c.state.isRunning
            }
            let matchesSearch = searchText.isEmpty ||
                c.displayName.localizedCaseInsensitiveContains(searchText) ||
                c.image.localizedCaseInsensitiveContains(searchText)
            return matchesFilter && matchesSearch
        }
    }
}

struct ContainersView: View {
    @Environment(AppState.self) private var appState
    @State private var model = ContainersModel()
    @State private var showingCreate = false

    var body: some View {
        NavigationStack {
            Group {
                if model.filtered.isEmpty && !model.isLoading {
                    EmptyStateView(title: "No Containers",
                                   message: "Nothing matches your filter.",
                                   systemImage: "shippingbox")
                } else {
                    List {
                        if model.updatesAvailableCount > 0 {
                            updateAllBanner
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .listRowSeparator(.hidden)
                        }
                        ForEach(model.filtered) { container in
                            NavigationLink {
                                ContainerDetailView(container: container)
                            } label: {
                                ContainerRow(container: container)
                            }
                            .swipeActions(edge: .leading) {
                                if !container.state.isRunning {
                                    Button {
                                        Task { await act(.start, container) }
                                    } label: { Label("Start", systemImage: "play.fill") }
                                    .tint(Theme.Color.running)
                                }
                                if container.updateAvailable {
                                    Button {
                                        Task { await runUpdate(container) }
                                    } label: { Label("Update", systemImage: "arrow.down.circle") }
                                    .tint(Theme.Color.accent)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                if container.state.isRunning {
                                    Button {
                                        Task { await act(.restart, container) }
                                    } label: { Label("Restart", systemImage: "arrow.clockwise") }
                                    .tint(Theme.Color.paused)
                                    Button(role: .destructive) {
                                        Task { await act(.stop, container) }
                                    } label: { Label("Stop", systemImage: "stop.fill") }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("Containers")
            .searchable(text: $model.searchText, prompt: "Search containers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("Filter", selection: $model.filter) {
                        ForEach(ContainersModel.Filter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                ToolbarItem(placement: .principal) {
                    EnvironmentMenu()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: Theme.Spacing.lg) {
                        Button {
                            Task { await checkUpdates() }
                        } label: {
                            if model.isCheckingUpdates {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(model.isCheckingUpdates)
                        Button {
                            showingCreate = true
                        } label: { Image(systemName: "plus") }
                    }
                }
            }
            .sheet(isPresented: $showingCreate) {
                CreateContainerView { Task { await reload() } }
            }
            .overlay(alignment: .bottom) {
                if let msg = model.statusMessage {
                    Text(msg)
                        .font(.footnote)
                        .padding(Theme.Spacing.md)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding()
                        .task {
                            try? await Task.sleep(for: .seconds(2.5))
                            model.statusMessage = nil
                        }
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
        }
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
                Task { await runUpdateAll() }
            } label: {
                if model.isUpdating {
                    ProgressView()
                } else {
                    Text("Update all").font(.subheadline.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.isUpdating)
        }
        .padding(Theme.Spacing.md)
        .background(Theme.Color.accentSoft)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.accent.opacity(0.25), lineWidth: 1)
        )
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
    }

    private func checkUpdates() async {
        guard let client = appState.client else { return }
        await model.checkUpdates(client)
    }

    private func runUpdate(_ container: DockerContainer) async {
        guard let client = appState.client else { return }
        await model.update(container, client: client)
    }

    private func runUpdateAll() async {
        guard let client = appState.client else { return }
        await model.updateAll(client)
    }

    private func act(_ action: ContainerAction, _ container: DockerContainer) async {
        guard let client = appState.client else { return }
        await model.perform(action, on: container, client: client)
    }
}

// MARK: - Row

struct ContainerRow: View {
    let container: DockerContainer

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            RoundedRectangle(cornerRadius: 3)
                .fill(container.state.color)
                .frame(width: 4)
                .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                Text(container.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(container.image)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: Theme.Spacing.sm) {
                    StatusBadge(state: container.state)
                    if let stack = container.stackName {
                        Label(stack, systemImage: "square.stack.3d.up")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if container.updateAvailable {
                        Pill(text: "Update", systemImage: "arrow.up")
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return ContainersView().environment(state)
}
