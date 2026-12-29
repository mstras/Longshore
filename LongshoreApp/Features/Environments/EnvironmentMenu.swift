import SwiftUI

/// Sleek capsule chip in the toolbar for switching between Docker hosts
/// (environments) managed by a single Dockhand instance via Hawser.
struct EnvironmentMenu: View {
    @Environment(AppState.self) private var appState
    // Toolbar items don't always resolve dynamic UIColors against the forced
    // appearance, so drive the chip's wash off SwiftUI's own colorScheme.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if !appState.environments.isEmpty {
            if appState.capabilities.contains(.multiHost) && appState.environments.count > 1 {
                Menu {
                    Section("Docker Hosts") {
                        ForEach(appState.environments) { env in
                            Button {
                                appState.selectEnvironment(env.id)
                            } label: {
                                Label(title(env),
                                      systemImage: env.id == appState.selectedEnvironmentID
                                          ? "checkmark"
                                          : (env.isOnline ? "circle.fill" : "circle"))
                            }
                        }
                    }
                } label: {
                    chipLabel(showChevron: true)
                }
            } else {
                chipLabel(showChevron: false)
            }
        }
    }

    private func chipLabel(showChevron: Bool) -> some View {
        let online = appState.currentEnvironment?.isOnline ?? true
        return HStack(spacing: 6) {
            Circle()
                .fill(online ? Theme.Color.running : Theme.Color.stopped)
                .frame(width: 7, height: 7)
            Text(appState.currentEnvironmentName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
        }
        .foregroundStyle(Theme.Color.accent)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(chipBackground)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.Color.accentBorder, lineWidth: 1))
    }

    /// accentSoft equivalent, resolved via the SwiftUI color scheme so it
    /// tracks the in-app appearance toggle inside the toolbar.
    private var chipBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.129, green: 0.094, blue: 0.031)   // 0x211808
            : Color(red: 0.965, green: 0.925, blue: 0.851)   // 0xF6ECD9
    }

    private func title(_ env: DockerEnvironment) -> String {
        if let n = env.runningContainers {
            let suffix = env.isLocal ? "" : " · \(env.typeLabel)"
            return "\(env.name)\(suffix) (\(n) running)"
        }
        return env.name
    }
}
