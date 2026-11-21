import SwiftUI

struct ServerListView: View {
    @Environment(AppState.self) private var appState
    @State private var showingAdd = false
    @State private var editingServer: Server?

    var body: some View {
        List {
            if appState.isDemoMode {
                Section {
                    Label("Demo Mode", systemImage: "play.circle.fill")
                        .foregroundStyle(Theme.Color.accent)
                }
            }

            Section("Servers") {
                ForEach(appState.servers) { server in
                    Button {
                        appState.select(server.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).foregroundStyle(.primary)
                                Text(server.displayHost)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if server.id == appState.selectedServerID && !appState.isDemoMode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.Color.accent)
                            }
                        }
                    }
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
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Color.background)
        .navigationTitle("Servers")
        .sheet(isPresented: $showingAdd) { AddServerView() }
        .sheet(item: $editingServer) { AddServerView(editing: $0) }
    }
}
