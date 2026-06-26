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
            .navigationTitle("Containers")
            .searchable(text: $model.searchText, prompt: "Search containers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("Filter", selection: $model.filter) {
                        ForEach(ContainersModel.Filter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingCreate = true
                    } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingCreate) {
                CreateContainerView { Task { await reload() } }
            }
            .refreshable { await reload() }
            .task { await reload() }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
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
