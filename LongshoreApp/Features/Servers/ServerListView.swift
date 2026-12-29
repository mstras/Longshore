import SwiftUI

struct ServerListView: View {
    @Environment(AppState.self) private var appState
    @State private var showingAdd = false
    @State private var editingServer: Server?

    var body: some View {
        List {
            if appState.isDemoMode {
                Section {
                    HStack {
                        Label("Demo Mode Active", systemImage: "play.circle.fill")
                            .foregroundStyle(Theme.Color.accent)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if !appState.servers.isEmpty {
                            Button("Exit") {
                                appState.select(appState.servers.first?.id)
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
            }

            Section("Servers") {
                ForEach(appState.servers) { server in
                    Button {
                        Haptics.selection()
                        appState.select(server.id)
                    } label: {
                        HStack(spacing: Theme.Spacing.md) {
                            Image(systemName: server.backendKind.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(server.backendKind.tint)
                                .frame(width: 34, height: 34)
                                .background(
                                    server.backendKind.tint.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(server.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if !server.pinnedCertificatePEM.isEmpty {
                                        Image(systemName: "lock.shield.fill")
                                            .font(.caption2)
                                            .foregroundStyle(Theme.Color.running)
                                    } else if server.allowInsecureTLS {
                                        Image(systemName: "exclamationmark.shield")
                                            .font(.caption2)
                                            .foregroundStyle(Theme.Color.paused)
                                    }
                                }
                                Text("\(server.backendKind.shortLabel) · \(server.displayHost) · \(server.authMethod.label)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if server.id == appState.selectedServerID && !appState.isDemoMode {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.Color.accent)
                            }
                        }
                    }
                    .pointerHover(cornerRadius: Theme.Radius.sm)
                    .swipeActions {
                        Button(role: .destructive) {
                            appState.deleteServer(server.id)
                        } label: { Label("Delete", systemImage: "trash") }
                        Button {
                            editingServer = server
                        } label: { Label("Edit", systemImage: "pencil") }
                        .tint(.gray)
                    }
                }

                Button {
                    showingAdd = true
                } label: {
                    Label("Add Server", systemImage: "plus")
                }
            }

            if !appState.isDemoMode {
                Section {
                    Button {
                        Haptics.impact(.light)
                        appState.enterDemoMode()
                    } label: {
                        Label("Explore Demo Mode", systemImage: "sparkles")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Servers")
        .sheet(isPresented: $showingAdd) { AddServerView() }
        .sheet(item: $editingServer) { AddServerView(editing: $0) }
    }
}
