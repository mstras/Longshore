import SwiftUI

struct MoreView: View {
    @Environment(AppState.self) private var appState
    @State private var environments: [DockerEnvironment] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Resources") {
                    NavigationLink {
                        VolumesView()
                    } label: { Label("Volumes", systemImage: "externaldrive.fill") }
                    NavigationLink {
                        NetworksView()
                    } label: { Label("Networks", systemImage: "network") }
                }

                if !environments.isEmpty {
                    Section("Environment") {
                        ForEach(environments) { env in
                            Button {
                                switchEnvironment(env)
                            } label: {
                                HStack {
                                    Label(env.name, systemImage: env.isOnline ? "circle.fill" : "circle")
                                        .foregroundStyle(.primary)
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(env.isOnline ? Theme.Color.running : Theme.Color.stopped, .primary)
                                    Spacer()
                                    if env.id == (appState.selectedServer?.selectedEnvironmentID ?? "") {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.Color.accent)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Connection") {
                    NavigationLink {
                        ServerListView()
                    } label: { Label("Servers", systemImage: "server.rack") }
                }

                Section {
                    NavigationLink {
                        AboutView()
                    } label: { Label("About", systemImage: "info.circle") }
                }
            }
            .navigationTitle("More")
            .task {
                guard let client = appState.client else { return }
                environments = (try? await client.environments()) ?? []
            }
        }
    }

    private func switchEnvironment(_ env: DockerEnvironment) {
        guard var server = appState.selectedServer else { return }
        server.selectedEnvironmentID = env.id
        appState.updateServer(server, secret: nil)
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.Color.accent)
                    Text("Longshore for iOS")
                        .font(.title3.weight(.semibold))
                    Text("A native client for Dockhand Docker management.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.md)
            }
            Section {
                InfoRow(label: "Version", value: "1.0.0")
                Link(destination: URL(string: "https://dockhand.pro")!) {
                    InfoRow(label: "Dockhand", value: "dockhand.pro")
                }
            }
            Section {
                Text("This is an independent, third-party client and is not affiliated with the Dockhand project.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
