import SwiftUI

struct MoreView: View {
    @Environment(AppState.self) private var appState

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

                if !appState.environments.isEmpty {
                    Section {
                        ForEach(appState.environments) { env in
                            Button {
                                appState.selectEnvironment(env.id)
                            } label: {
                                HStack(spacing: Theme.Spacing.md) {
                                    Image(systemName: env.isOnline ? "circle.fill" : "circle")
                                        .font(.caption)
                                        .foregroundStyle(env.isOnline ? Theme.Color.running : Theme.Color.stopped)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(env.name).foregroundStyle(.primary)
                                        Text(env.hostname ?? env.typeLabel)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if env.id == appState.selectedEnvironmentID {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.Color.accent)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Environments")
                    } footer: {
                        Text("Docker hosts managed by this Dockhand instance via Hawser.")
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
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("More")
        }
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
                InfoRow(label: "Version", value: "1.1.0")
                InfoRow(label: "Built for Dockhand", value: "v1.0.58+")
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
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
