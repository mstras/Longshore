import SwiftUI

@MainActor
@Observable
final class StacksModel {
    var stacks: [ComposeStack] = []
    var isLoading = false
    var busyStackID: String?
    var errorMessage: String?
    var statusMessage: String?
    var searchText = ""

    func load(_ client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        do { stacks = try await client.stacks() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    func toggle(_ stack: ComposeStack, client: any ContainerBackend) async {
        busyStackID = stack.id
        defer { busyStackID = nil }
        let start = !stack.state.isRunning
        do {
            try await client.setStack(stack.name, running: start)
            Haptics.notify(.success)
            statusMessage = "\(stack.name) \(start ? "started" : "stopped")."
            await load(client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    func restart(_ stack: ComposeStack, client: any ContainerBackend) async {
        busyStackID = stack.id
        defer { busyStackID = nil }
        do {
            try await client.restartStack(stack.name)
            Haptics.notify(.success)
            statusMessage = "\(stack.name) restarted."
            await load(client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    var filtered: [ComposeStack] {
        guard !searchText.isEmpty else { return stacks }
        return stacks.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }
}

struct StacksView: View {
    @Environment(AppState.self) private var appState
    var isEmbeddedInSplit = false

    @State private var model = StacksModel()
    @State private var isSearchPresented = false

    var body: some View {
        @Bindable var state = appState
        if isEmbeddedInSplit {
            stacksList
        } else {
            NavigationStack {
                stacksList
                    .navigationDestination(item: $state.selectedStack) { stack in
                        StackDetailView(stack: stack)
                    }
            }
        }
    }

    private var stacksList: some View {
        List {
            if let error = model.errorMessage {
                ErrorBanner(message: error) { Task { await reload() } }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if appState.capabilities.contains(.stacksRead)
                && !appState.capabilities.contains(.stacksWrite)
                && !model.stacks.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("Read-only — grouped from Compose project labels on this Docker host. Start/stop isn't available for a raw Docker Engine.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if model.filtered.isEmpty && !model.isLoading {
                EmptyStateView(
                    title: model.stacks.isEmpty ? "No Stacks" : "No Matches",
                    message: model.stacks.isEmpty
                        ? (appState.capabilities.contains(.stacksWrite)
                            ? "No Compose stacks found on this environment."
                            : "No containers with Compose project labels were found on this Docker host.")
                        : "No stacks match \"\(model.searchText)\".",
                    systemImage: "square.stack.3d.up"
                )
                .frame(minHeight: 280)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(model.filtered) { stack in
                    Button {
                        if isEmbeddedInSplit { Haptics.selection() }
                        appState.selectedStack = stack
                    } label: {
                        stackCard(stack)
                    }
                    .buttonStyle(.plain)
                    .pointerHover()
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing) {
                        if appState.capabilities.contains(.stacksWrite) && !appState.isReadOnly {
                            Button {
                                Task { await restart(stack) }
                            } label: { Label("Restart", systemImage: "arrow.clockwise") }
                            .tint(Theme.Color.paused)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .navigationTitle("Stacks")
        .searchable(
            text: $model.searchText,
            isPresented: $isSearchPresented,
            prompt: "Search stacks"
        )
        .toolbar {
            if !isEmbeddedInSplit {
                ToolbarItem(placement: .topBarLeading) {
                    EnvironmentMenu()
                }
                .plainToolbarChrome()
            }
        }
        .toast($model.statusMessage)
        .refreshable { await reload() }
        .task { await reload() }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .stacks else { return }
            Task { await reload() }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            guard appState.selectedTab == .stacks else { return }
            isSearchPresented = true
        }
    }

    private func stackCard(_ stack: ComposeStack) -> some View {
        let count = stack.serviceCount ?? 0
        let isSelected = isEmbeddedInSplit && appState.selectedStack?.id == stack.id
        return Card(
            padding: 14,
            background: isSelected ? Theme.Color.accentSoft : Theme.Color.surface,
            border: isSelected ? Theme.Color.accentBorder : Theme.Color.border
        ) {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(stack.state.color.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.body)
                        .foregroundStyle(stack.state.color)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(stack.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        StatusBadge(state: stack.state)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("\(count) service\(count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if appState.capabilities.contains(.stacksWrite) && !appState.isReadOnly {
                    Button {
                        Haptics.impact(.light)
                        Task { await toggle(stack) }
                    } label: {
                        if model.busyStackID == stack.id {
                            ProgressView().controlSize(.small)
                                .frame(width: 34, height: 34)
                        } else {
                            Image(systemName: stack.state.isRunning ? "stop.fill" : "play.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(stack.state.isRunning ? Theme.Color.error : Theme.Color.running)
                                .frame(width: 34, height: 34)
                                .background((stack.state.isRunning ? Theme.Color.error : Theme.Color.running).opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .disabled(model.busyStackID != nil)
                } else {
                    Pill(text: "Read-only", tint: Theme.Color.stopped)
                }
            }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
        if let selected = appState.selectedStack,
           let refreshed = model.stacks.first(where: { $0.id == selected.id }) {
            appState.selectedStack = refreshed
        }
    }

    private func toggle(_ stack: ComposeStack) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.toggle(stack, client: client)
    }

    private func restart(_ stack: ComposeStack) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.restart(stack, client: client)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return StacksView().environment(state)
}
