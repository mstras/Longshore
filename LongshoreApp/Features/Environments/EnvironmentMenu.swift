import SwiftUI

/// Sleek capsule chip in the toolbar for switching between Docker hosts
/// (environments) managed by a single Dockhand instance via Hawser.
struct EnvironmentMenu: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if !appState.environments.isEmpty {
            if appState.canShowFleet || (appState.capabilities.contains(.multiHost) && appState.environments.count > 1) {
                Menu {
                    if appState.canShowFleet {
                        Section {
                            Button {
                                appState.openFleet()
                            } label: {
                                Label("View All Environments", systemImage: "rectangle.3.group")
                            }
                        }
                    }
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
        // A translucent accent fill composites over whatever the nav bar
        // actually is, so the chip reads correctly in light AND dark without
        // depending on the (unreliable) toolbar color-scheme resolution.
        .background(Theme.Color.accent.opacity(0.16))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.Color.accentBorder, lineWidth: 1))
    }

    private func title(_ env: DockerEnvironment) -> String {
        if let n = env.runningContainers {
            let suffix = env.isLocal ? "" : " · \(env.typeLabel)"
            return "\(env.name)\(suffix) (\(n) running)"
        }
        return env.name
    }
}
