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
    }
}
