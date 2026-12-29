import SwiftUI

struct MoreView: View {
    enum Mode {
        case full
        case settingsOnly
    }

    @Environment(AppState.self) private var appState
    @AppStorage("longshore.appearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("longshore.pollInterval") private var pollInterval: Double = 2.0

    var mode: Mode = .full

    @State private var confirmSystemPrune = false
    @State private var isPruning = false
    @State private var toastMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        ErrorBanner(message: errorMessage)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                if mode == .full {
                    Section("Resources") {
                        NavigationLink {
                            VolumesView()
                        } label: { Label("Volumes", systemImage: "externaldrive.fill") }
                        NavigationLink {
                            NetworksView()
                        } label: { Label("Networks", systemImage: "network") }
                    }
                }

                if appState.capabilities.contains(.multiHost) && !appState.environments.isEmpty {
                    Section(appState.selectedServer?.backendKind == .portainer ? "Hosts (Portainer)" : "Hosts (Hawser)") {
                        NavigationLink {
                            EnvironmentsView()
                        } label: {
                            HStack {
                                Label("Environments", systemImage: "point.3.connected.trianglepath.dotted")
                                Spacer()
                                Text(appState.currentEnvironmentName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if appState.capabilities.contains(.systemPrune) {
                    Section("Maintenance") {
                        Button(role: .destructive) {
                            confirmSystemPrune = true
                        } label: {
                            HStack {
                                Label("Prune Unused System Data", systemImage: "sparkles.rectangle.stack")
                                Spacer()
                                if isPruning { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isPruning)
                    }
                }

                Section("Appearance") {
                    AppearanceSwitcher(selection: $appearanceRaw)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }

                Section("Telemetry") {
                    Picker("Stats Poll Interval", selection: $pollInterval) {
                        Text("2 seconds").tag(2.0)
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                    }
                }

                if mode == .full {
                    Section("Connection") {
                        NavigationLink {
                            ServerListView()
                        } label: {
                            HStack {
                                Label("Servers", systemImage: "server.rack")
                                Spacer()
                                Text(appState.activeServerTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        AboutView()
                    } label: { Label("About Longshore", systemImage: "info.circle") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .navigationTitle(mode == .settingsOnly ? "Settings" : "More")
            .confirmationDialog(
                "Prune unused Docker data?",
                isPresented: $confirmSystemPrune,
                titleVisibility: .visible
            ) {
                Button("System Prune", role: .destructive) {
                    Task { await runSystemPrune() }
                }
            } message: {
                Text("Removes stopped containers, unused networks, and dangling images on \(appState.currentEnvironmentName).")
            }
            .toast($toastMessage)
        }
    }

    private func runSystemPrune() async {
        guard let client = appState.client else { return }
        isPruning = true
        errorMessage = nil
        defer { isPruning = false }
        do {
            let summary = try await client.systemPrune()
            Haptics.notify(.success)
            toastMessage = summary.reclaimedBytes > 0
                ? "Reclaimed \(Format.bytes(summary.reclaimedBytes))."
                : "System prune complete."
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Hawser Environments View (matches environments.png)

struct EnvironmentsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text(appState.selectedServer?.backendKind == .portainer
                     ? "Docker endpoints on this Portainer instance"
                     : "Docker hosts on this Dockhand instance")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)

                if horizontalSizeClass == .regular {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.Spacing.md)],
                        spacing: Theme.Spacing.md
                    ) {
                        ForEach(appState.environments) { env in
                            let isSelected = env.id == appState.selectedEnvironmentID
                            Button {
                                appState.selectEnvironment(env.id)
                            } label: {
                                environmentCard(env, selected: isSelected)
                            }
                            .buttonStyle(ScalePressButtonStyle())
                            .pointerHover()
                        }
                    }
                } else {
                    ForEach(appState.environments) { env in
                        let isSelected = env.id == appState.selectedEnvironmentID
                        Button {
                            appState.selectEnvironment(env.id)
                        } label: {
                            environmentCard(env, selected: isSelected)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                    }
                }

                Text(appState.selectedServer?.backendKind == .portainer
                     ? "Endpoints are managed inside Portainer."
                     : "Hosts are added in Dockhand via Hawser agents.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, Theme.Spacing.xs)
                    .padding(.horizontal, 4)
            }
            .padding(Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .readableWidth(Theme.Layout.dashboardMaxWidth)
        }
        .background(ScreenBackground())
        .navigationTitle("Environments")
        .refreshable { await appState.loadEnvironments() }
    }

    private func environmentCard(_ env: DockerEnvironment, selected: Bool) -> some View {
        let iconTint: Color = selected ? Theme.Color.accent : (env.isOnline ? Theme.Color.indigo : Theme.Color.stopped)
        return Card(
            padding: 15,
            background: selected ? Theme.Color.accentSoft : Theme.Color.surface,
            border: selected ? Theme.Color.accentBorder : Theme.Color.border
        ) {
            VStack(spacing: 13) {
                HStack(spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(selected ? Theme.Color.accent.opacity(0.14) : Theme.Color.surfaceRaised)
                            .frame(width: 42, height: 42)
                        Image(systemName: "server.rack")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(iconTint)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(env.name)
                                .font(.body.weight(.bold))
                                .foregroundStyle(.primary)
                            if !env.isLocal {
                                Text("· \(env.typeLabel)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(env.hostname ?? env.typeLabel)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.Color.accent)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }

                HairlineDivider()

                HStack(spacing: 18) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(env.isOnline ? Theme.Color.running : Theme.Color.stopped)
                            .frame(width: 7, height: 7)
                        Text(env.isOnline ? "Online" : "Offline")
                    }
                    if env.isOnline, let running = env.runningContainers {
                        HStack(spacing: 3) {
                            Text("\(running)").fontWeight(.bold).foregroundStyle(.primary)
                            Text("running")
                        }
                    }
                    if env.isOnline, let total = env.totalContainers {
                        HStack(spacing: 3) {
                            Text("\(total)").fontWeight(.bold).foregroundStyle(.primary)
                            Text("total")
                        }
                    }
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .opacity(env.isOnline ? 1 : 0.62)
    }
}

// MARK: - About

struct AboutView: View {
    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.3.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "4"
        return "\(short) (\(build))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.Color.accentSoft)
                            .frame(width: 72, height: 72)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(Theme.Color.accentBorder, lineWidth: 1)
                            )
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(Theme.Color.accent)
                    }
                    Text("Longshore for iOS")
                        .font(.title3.weight(.bold))
                    Text("A native SwiftUI client for Dockhand, Portainer, and Docker Engine.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.md)
            }
            Section {
                InfoRow(label: "Version", value: appVersion, monospaced: true)
                InfoRow(label: "Backends", value: "Dockhand · Portainer · Docker")
                Link(destination: URL(string: "https://dockhand.pro")!) {
                    InfoRow(label: "Dockhand", value: "dockhand.pro")
                }
            }
            Section {
                Text("This is an independent, third-party client and is not affiliated with Dockhand, Portainer, or Docker.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
