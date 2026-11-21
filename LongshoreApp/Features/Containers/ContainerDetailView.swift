import SwiftUI

@MainActor
@Observable
final class ContainerDetailModel {
    var stats: ContainerStats?
    var statusMessage: String?
    var isBusy = false

    private var pollTask: Task<Void, Never>?

    func startPolling(_ client: APIClient, id: String) {
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                if let s = try? await client.stats(for: id) { self.stats = s }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func perform(_ action: ContainerAction, id: String, client: APIClient) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.perform(action, on: id)
            statusMessage = "\(action.label) succeeded."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func update(id: String, client: APIClient) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.updateContainer(id: id)
            statusMessage = "Update started."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

struct ContainerDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let container: DockerContainer

    @State private var model = ContainerDetailModel()
    @State private var confirmingAction: ContainerAction?
    @State private var showingRecreate = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                header
                if let stats = model.stats { statsCard(stats) }
                if container.updateAvailable {
                    Button {
                        Task { await runUpdate() }
                    } label: {
                        Label("Update available — pull & recreate", systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.isBusy)
                }
                actionsCard
                detailsCard
                NavigationLink {
                    ContainerLogsView(container: container)
                } label: {
                    Label("View Logs", systemImage: "doc.plaintext")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                NavigationLink {
                    ContainerTerminalView(container: container)
                } label: {
                    Label("Terminal", systemImage: "terminal")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!container.state.isRunning)

                Button {
                    showingRecreate = true
                } label: {
                    Label("Duplicate / Recreate", systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(Theme.Spacing.lg)
        }
        .background(Theme.Color.background)
        .navigationTitle(container.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let client = appState.client, container.state.isRunning {
                model.startPolling(client, id: container.id)
            }
        }
        .onDisappear { model.stopPolling() }
        .sheet(isPresented: $showingRecreate) {
            CreateContainerView(basedOn: container)
        }
        .confirmationDialog("Are you sure?", isPresented: confirmBinding, titleVisibility: .visible) {
            if let action = confirmingAction {
                Button(action.label, role: action.isDestructive ? .destructive : nil) {
                    Task { await run(action) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let msg = model.statusMessage {
                Text(msg)
                    .font(.footnote)
                    .padding(Theme.Spacing.md)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(for: .seconds(2.5))
                        model.statusMessage = nil
                    }
            }
        }
    }

    private var header: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                StatusBadge(state: container.state)
                Text(container.image)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                if let status = container.status {
                    Text(status).font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func statsCard(_ stats: ContainerStats) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("Live Stats").font(.headline)
                usageRow("CPU", Format.percent(stats.cpuPercent / 100), stats.cpuPercent / 100, .orange)
                usageRow("Memory",
                         "\(Format.bytes(stats.memUsageBytes)) / \(Format.bytes(stats.memLimitBytes))",
                         stats.memPercent, Theme.Color.accent)
            }
        }
    }

    private func usageRow(_ label: String, _ value: String, _ fraction: Double, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline.weight(.medium))
                Spacer()
                Text(value).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            UsageBar(fraction: fraction, tint: tint)
        }
    }

    private var actionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("Actions").font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                          spacing: Theme.Spacing.sm) {
                    ForEach(availableActions) { action in
                        Button {
                            if action.isDestructive { confirmingAction = action }
                            else { Task { await run(action) } }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: action.systemImage)
                                Text(action.label).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.bordered)
                        .tint(action.isDestructive ? Theme.Color.error : Theme.Color.accent)
                    }
                }
                .disabled(model.isBusy)
            }
        }
    }

    private var detailsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("Details").font(.headline)
                InfoRow(label: "ID", value: String(container.id.prefix(12)))
                if let stack = container.stackName { InfoRow(label: "Stack", value: stack) }
                if let ports = container.ports, !ports.isEmpty {
                    InfoRow(label: "Ports", value: ports.map(\.description).joined(separator: ", "))
                }
            }
        }
    }

    private var availableActions: [ContainerAction] {
        if container.state.isRunning {
            return [.restart, .stop, .pause, .kill, .remove]
        } else if container.state == .paused {
            return [.unpause, .stop, .remove]
        } else {
            return [.start, .remove]
        }
    }

    private var confirmBinding: Binding<Bool> {
        Binding(get: { confirmingAction != nil },
                set: { if !$0 { confirmingAction = nil } })
    }

    private func run(_ action: ContainerAction) async {
        guard let client = appState.client else { return }
        await model.perform(action, id: container.id, client: client)
        confirmingAction = nil
        if action == .remove { dismiss() }
    }

    private func runUpdate() async {
        guard let client = appState.client else { return }
        await model.update(id: container.id, client: client)
    }
}
