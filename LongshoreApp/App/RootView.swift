import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.client == nil {
            WelcomeView()
        } else {
            MainTabView()
        }
    }
}

// MARK: - Welcome / first run

struct WelcomeView: View {
    @Environment(AppState.self) private var appState
    @State private var showingAdd = false

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.xl) {
                Spacer()
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Theme.Color.accent)
                VStack(spacing: Theme.Spacing.sm) {
                    Text("Longshore")
                        .font(.largeTitle.weight(.bold))
                    Text("Manage your Docker containers, stacks, and images from anywhere.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Spacing.xl)
                }
                Spacer()
                VStack(spacing: Theme.Spacing.md) {
                    Button {
                        showingAdd = true
                    } label: {
                        Text("Add a Server")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button("Explore Demo") { appState.enterDemoMode() }
                        .controlSize(.large)
                }
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .sheet(isPresented: $showingAdd) {
                AddServerView()
            }
        }
    }
}

// MARK: - Tab bar

struct MainTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "square.grid.2x2.fill") }

            ContainersView()
                .tabItem { Label("Containers", systemImage: "shippingbox.fill") }

            StacksView()
                .tabItem { Label("Stacks", systemImage: "square.stack.3d.up.fill") }

            ImagesView()
                .tabItem { Label("Images", systemImage: "opticaldisc.fill") }

            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle.fill") }
        }
        // Re-create tab content when the active server changes.
        .id(appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none"))
    }
}
