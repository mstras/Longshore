import SwiftUI

/// Toolbar control for switching between the Docker hosts (environments) a single
/// Dockhand instance manages via Hawser. Hidden when there's only one environment,
/// so single-host setups see no extra chrome.
struct EnvironmentMenu: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.environments.count > 1 {
            Menu {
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
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                    Text(appState.currentEnvironmentName)
                        .lineLimit(1)
                }
                .font(.subheadline.weight(.medium))
            }
        }
    }

    private func title(_ env: DockerEnvironment) -> String {
        if let n = env.runningContainers { return "\(env.name) · \(n) running" }
        return env.name
    }
}
