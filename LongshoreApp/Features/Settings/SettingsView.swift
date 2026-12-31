import SwiftUI
import UIKit

struct MoreView: View {
    enum Mode {
        case full
        case settingsOnly
    }

    @Environment(AppState.self) private var appState
    @Environment(AppLockManager.self) private var appLock
    @AppStorage("longshore.appearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("longshore.pollInterval") private var pollInterval: Double = 2.0
    @AppStorage(NotificationSettings.enabledKey) private var notificationsEnabled = false
    @AppStorage(NotificationSettings.alertHealthKey) private var alertHealth = true
    @AppStorage(NotificationSettings.alertUpdatesKey) private var alertUpdates = true
    @AppStorage(NotificationSettings.lastCheckDateKey) private var lastCheckTimestamp: Double = 0
    @AppStorage(NotificationSettings.lastCheckSummaryKey) private var lastCheckSummary = ""

    var mode: Mode = .full

    @State private var confirmSystemPrune = false
    @State private var isPruning = false
    @State private var isCheckingNotifications = false
    @State private var notificationsDenied = false
    @State private var isTogglingAppLock = false
    @State private var authAvailability: DeviceAuthAvailability = .faceID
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

                if appState.capabilities.contains(.systemPrune) && !appState.isReadOnly {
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

                securitySection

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

                notificationsSection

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
            .task {
                authAvailability = appLock.availability()
                guard notificationsEnabled else { return }
                NotificationManager.shared.installForegroundDelegate()
                let status = await NotificationManager.shared.authorizationStatus()
                notificationsDenied = (status == .denied)
            }
        }
    }

    private var biometricLockBinding: Binding<Bool> {
        Binding(
            get: { appLock.isEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        isTogglingAppLock = true
                        defer { isTogglingAppLock = false }
                        let enabled = await appLock.enableWithAuthentication()
                        if !enabled {
                            toastMessage = "Verification failed — App Lock stays off."
                        }
                    }
                } else {
                    appLock.disable()
                }
            }
        )
    }

    private var readOnlyBinding: Binding<Bool> {
        Binding(
            get: { appState.isReadOnly },
            set: { newValue in
                Haptics.selection()
                appState.isReadOnly = newValue
                toastMessage = newValue ? "Read-only mode enabled." : "Read-only mode disabled."
            }
        )
    }

    private var securitySection: some View {
        Section {
            Toggle(isOn: biometricLockBinding) {
                Label("Require \(authAvailability.label) to Unlock", systemImage: authAvailability.symbolName)
            }
            .disabled(authAvailability == .unavailable || isTogglingAppLock)

            Toggle(isOn: readOnlyBinding) {
                HStack(spacing: 8) {
                    Label("Read-Only Mode", systemImage: "lock.fill")
                    if appState.isReadOnly {
                        Pill(text: "ON", tint: Theme.Color.paused)
                    }
                }
            }
        } header: {
            Text("Security")
        } footer: {
            if authAvailability == .unavailable {
                Text("Set a device passcode in iOS Settings to enable App Lock. Read-only mode blocks all mutating actions across Longshore.")
            } else {
                Text("App Lock requires \(authAvailability.label) (or your device passcode) on launch and after backgrounding. Read-only mode blocks all mutating actions across Longshore.")
            }
        }
    }

    private var supportsBackgroundAlerts: Bool {
        appState.isDemoMode || appState.selectedServer?.backendKind == .dockhand
    }

    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { notificationsEnabled },
            set: { newValue in
                if newValue {
                    Task { await enableNotifications() }
                } else {
                    notificationsEnabled = false
                    notificationsDenied = false
                    BackgroundRefreshManager.shared.cancelPending()
                }
            }
        )
    }

    private var notificationsSection: some View {
        Section {
            if supportsBackgroundAlerts {
                Toggle("Background Alerts", isOn: notificationsBinding)

                if notificationsDenied {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notification permission is disabled in iOS Settings.")
                            .font(.caption)
                            .foregroundStyle(Theme.Color.error)
                        Button("Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.vertical, 2)
                }

                if notificationsEnabled {
                    Toggle("Down & Unhealthy Hosts", isOn: $alertHealth)
                    Toggle("Updates Available", isOn: $alertUpdates)

                    Button {
                        Task { await runCheckNow(showToast: true) }
                    } label: {
                        HStack {
                            Label("Run Check Now", systemImage: "arrow.clockwise")
                            Spacer()
                            if isCheckingNotifications {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isCheckingNotifications)

                    Button {
                        Task {
                            let sent = await NotificationManager.shared.sendTestNotification()
                            if sent {
                                Haptics.notify(.success)
                                toastMessage = "Test notification sent."
                            } else {
                                notificationsDenied = true
                                Haptics.notify(.error)
                            }
                        }
                    } label: {
                        Label("Send Test Notification", systemImage: "bell.badge")
                    }
                }
            } else {
                Text("Background fleet alerts are currently available for Dockhand servers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Notifications")
        } footer: {
            if supportsBackgroundAlerts {
                VStack(alignment: .leading, spacing: 4) {
                    Text("iOS schedules background checks opportunistically to alert you when hosts go offline, containers become unhealthy, or new updates appear.")
                    if !lastCheckSummary.isEmpty {
                        if lastCheckTimestamp > 0 {
                            let date = Date(timeIntervalSince1970: lastCheckTimestamp)
                            Text("Last check (\(date.formatted(date: .abbreviated, time: .shortened))): \(lastCheckSummary)")
                        } else {
                            Text("Last check: \(lastCheckSummary)")
                        }
                    }
                }
            }
        }
    }

    private func enableNotifications() async {
        let granted = await NotificationManager.shared.requestAuthorization()
        if granted {
            notificationsEnabled = true
            notificationsDenied = false
            BackgroundRefreshManager.shared.scheduleIfEnabled()
            Haptics.notify(.success)
            await runCheckNow(showToast: false)
        } else {
            notificationsEnabled = false
            notificationsDenied = true
            BackgroundRefreshManager.shared.cancelPending()
            Haptics.notify(.error)
        }
    }

    private func runCheckNow(showToast: Bool) async {
        isCheckingNotifications = true
        defer { isCheckingNotifications = false }
        let result = await BackgroundRefreshManager.shared.runHealthCheck(
            demoMode: appState.isDemoMode,
            clientOverride: appState.client
        )
        if showToast {
            toastMessage = result.summary
        }
    }

    private func runSystemPrune() async {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        isPruning = true
        errorMessage = nil
        let handle = OperationActivityManager.shared.start(
            kind: .systemPrune,
            title: "System prune",
            detail: "Cleaning unused Docker data…",
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName
        )
        defer {
            handle.cancelIfUnfinished()
            isPruning = false
        }
        do {
            let summary = try await client.systemPrune()
            Haptics.notify(.success)
            let detail = summary.reclaimedBytes > 0
                ? "Reclaimed \(Format.bytes(summary.reclaimedBytes))"
                : "System prune complete"
            toastMessage = "\(detail)."
            await handle.succeed(detail: detail)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            await handle.fail(detail: error.localizedDescription)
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
                    AppBrandIcon(size: 72, cornerRadius: 16)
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
