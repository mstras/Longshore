import SwiftUI

// MARK: - Volumes

struct VolumesView: View {
    @Environment(AppState.self) private var appState
    @State private var volumes: [DockerVolume] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            if let error { ErrorBanner(message: error).listRowInsets(EdgeInsets()) }
            ForEach(volumes) { volume in
                VStack(alignment: .leading, spacing: 4) {
                    Text(volume.name).font(.body.weight(.medium)).lineLimit(1)
                    if let mount = volume.mountpoint {
                        Text(mount).font(.caption.monospaced())
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    if let driver = volume.driver {
                        Text(driver).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Volumes")
        .overlay {
            if volumes.isEmpty && loaded {
                EmptyStateView(title: "No Volumes", message: "No volumes found.", systemImage: "externaldrive")
            }
        }
        .task {
            guard let client = appState.client else { return }
            do { volumes = try await client.volumes() } catch { self.error = error.localizedDescription }
            loaded = true
        }
    }
}

// MARK: - Networks

struct NetworksView: View {
    @Environment(AppState.self) private var appState
    @State private var networks: [DockerNetwork] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            if let error { ErrorBanner(message: error).listRowInsets(EdgeInsets()) }
            ForEach(networks) { network in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(network.name).font(.body.weight(.medium))
                        Text("\(network.driver ?? "—") · \(network.scope ?? "—")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "network").foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Networks")
        .overlay {
            if networks.isEmpty && loaded {
                EmptyStateView(title: "No Networks", message: "No networks found.", systemImage: "network")
            }
        }
        .task {
            guard let client = appState.client else { return }
            do { networks = try await client.networks() } catch { self.error = error.localizedDescription }
            loaded = true
        }
    }
}
