import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.client == nil {
            WelcomeView()
        } else {
            MainTabView()
                // Keyed to the server (not the environment) so switching Hawser
                // hosts doesn't re-fetch the environment list on every switch.
                .task(id: serverKey) { await appState.loadEnvironments() }
        }
    }

    private var serverKey: String {
        appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none")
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

                VStack(spacing: Theme.Spacing.lg) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Theme.Color.accentSoft)
                            .frame(width: 84, height: 84)
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(Theme.Color.accentBorder, lineWidth: 1)
                            )
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(Theme.Color.accent)
                    }

                    VStack(spacing: Theme.Spacing.sm) {
                        Text("Longshore")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        Text("Native iOS control for your Dockhand, Portainer, and Docker Engine hosts.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Theme.Spacing.lg)
                    }
                }

                Card(padding: Theme.Spacing.md) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        featureRow("gauge.with.dots.needle.33percent", "Live Telemetry", "CPU, memory rings, and per-container sparklines")
                        HairlineDivider()
                        featureRow("point.3.connected.trianglepath.dotted", "Multi-Backend Support", "Connect to Dockhand, Portainer, or Docker Engine")
                        HairlineDivider()
                        featureRow("terminal.fill", "Logs & Interactive Shell", "Live log streaming and interactive container exec")
                    }
                }
                .padding(.horizontal, Theme.Spacing.lg)

                Spacer()

                VStack(spacing: Theme.Spacing.md) {
                    Button {
                        Haptics.impact(.medium)
                        showingAdd = true
                    } label: {
                        Text("Add a Server")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        Haptics.impact(.light)
                        appState.enterDemoMode()
                    } label: {
                        Text("Explore Demo Mode")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ScreenBackground())
            .sheet(isPresented: $showingAdd) {
                AddServerView()
            }
        }
    }

    private func featureRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.Color.accent)
                .frame(width: 32, height: 32)
                .background(Theme.Color.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Tab bar

struct MainTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        TabView(selection: $state.selectedTab) {
            DashboardView()
                .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }
                .tag(AppTab.overview)

            ContainersView()
                .tabItem { Label("Containers", systemImage: "shippingbox.fill") }
                .tag(AppTab.containers)

            if appState.capabilities.contains(.stacksRead) {
                StacksView()
                    .tabItem { Label("Stacks", systemImage: "square.stack.3d.up.fill") }
                    .tag(AppTab.stacks)
            }

            ImagesView()
                .tabItem { Label("Images", systemImage: "opticaldisc.fill") }
                .tag(AppTab.images)

            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle.fill") }
                .tag(AppTab.more)
        }
        // Re-create tab content when the active server OR environment changes, so
        // every tab reloads against the newly selected Hawser host.
        .id("\(appState.selectedServerID?.uuidString ?? (appState.isDemoMode ? "demo" : "none"))-\(appState.selectedEnvironmentID)")
    }
}
