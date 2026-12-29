import SwiftUI

@main
struct LongshoreApp: App {
    @State private var appState = AppState()
    @AppStorage("longshore.appearance") private var appearanceRaw = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .tint(Theme.Color.accent)
                .preferredColorScheme(appearance.colorScheme)
        }
        .commands {
            CommandMenu("Navigate") {
                Button("Overview") {
                    appState.selectTab(.overview)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Containers") {
                    appState.selectTab(.containers)
                }
                .keyboardShortcut("2", modifiers: .command)

                if appState.capabilities.contains(.stacksRead) {
                    Button("Stacks") {
                        appState.selectTab(.stacks)
                    }
                    .keyboardShortcut("3", modifiers: .command)
                }

                Button("Images") {
                    appState.selectTab(.images)
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("Settings") {
                    appState.selectTab(.settings)
                }
                .keyboardShortcut("5", modifiers: .command)
            }

            CommandGroup(after: .toolbar) {
                Button("Refresh") {
                    appState.triggerRefresh()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Find") {
                    appState.triggerSearchFocus()
                }
                .keyboardShortcut("f", modifiers: .command)
            }
        }
    }
}
