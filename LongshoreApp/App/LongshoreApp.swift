import SwiftUI

@main
struct LongshoreApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .tint(Theme.Color.accent)
        }
    }
}
