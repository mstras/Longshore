import SwiftUI

@MainActor
@Observable
final class DashboardModel {
    var info: SystemInfo?
    var containers: [DockerContainer] = []
    var isLoading = false
    var errorMessage: String?

    func load(_ client: APIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            async let info = client.systemInfo()
            async let containers = client.containers()
            self.info = try await info
            self.containers = try await containers
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    var runningCount: Int { containers.filter { $0.state.isRunning }.count }
    var totalCount: Int { containers.count }
}

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @State private var model = DashboardModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    if let error = model.errorMessage {
                        ErrorBanner(message: error)
                    }
                    metricsGrid
                    if let info = model.info {
                        systemCard(info)
                    }
                    recentContainers
                }
                .padding(Theme.Spacing.lg)
            }
            .background(Theme.Color.background)
            .navigationTitle(appState.selectedServer?.name ?? "Demo")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ServerListView()
                    } label: { Image(systemName: "server.rack") }
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
            .overlay {
                if model.isLoading && model.info == nil {
                    ProgressView()
                }
            }
        }
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.md) {
            MetricTile(title: "Running", value: "\(model.runningCount)",
                       systemImage: "play.circle.fill", tint: Theme.Color.running)
            MetricTile(title: "Containers", value: "\(model.totalCount)",
                       systemImage: "shippingbox.fill")
            MetricTile(title: "Images", value: "\(model.info?.imagesCount ?? 0)",
                       systemImage: "opticaldisc.fill", tint: .purple)
            MetricTile(title: "CPUs", value: "\(model.info?.cpuCount ?? 0)",
                       systemImage: "cpu.fill", tint: .orange)
        }
    }

    private func systemCard(_ info: SystemInfo) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("System").font(.headline)
                InfoRow(label: "Docker", value: info.dockerVersion ?? "—")
                InfoRow(label: "OS", value: info.osName ?? "—")
                InfoRow(label: "Memory", value: Format.bytes(info.memTotalBytes))
                InfoRow(label: "Stopped", value: "\(info.containersStopped)")
            }
        }
    }

    private var recentContainers: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Containers").font(.headline)
            ForEach(model.containers.prefix(5)) { container in
                NavigationLink {
                    ContainerDetailView(container: container)
                } label: {
                    ContainerRow(container: container)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
        publishWidgetSnapshot()
    }

    private func publishWidgetSnapshot() {
        let name = appState.isDemoMode ? "Demo" : (appState.selectedServer?.name ?? "Dockhand")
        let top = model.containers.prefix(6).map {
            SnapshotContainer(name: $0.displayName, running: $0.state.isRunning)
        }
        let snapshot = DockhandSnapshot(
            serverName: name,
            running: model.runningCount,
            stopped: max(0, model.totalCount - model.runningCount),
            images: model.info?.imagesCount ?? 0,
            top: Array(top),
            updated: Date()
        )
        WidgetBridge.write(snapshot)
    }
}

// MARK: - Small shared rows

struct InfoRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message).font(.footnote)
        }
        .foregroundStyle(Theme.Color.error)
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Color.error.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sm))
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return DashboardView().environment(state)
}
