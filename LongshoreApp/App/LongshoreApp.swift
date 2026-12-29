import SwiftUI
import UIKit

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
                // preferredColorScheme styles SwiftUI views but does not set the
                // UIKit window's style, so navigation large titles and other
                // UIKit-drawn text stay in the *system* scheme and wash out when
                // the in-app toggle differs. Mirror the choice onto the windows.
                .onAppear { Self.applyWindowStyle(appearance.uiStyle) }
                .onChange(of: appearanceRaw) { _, _ in Self.applyWindowStyle(appearance.uiStyle) }
        }
    }

    private static func applyWindowStyle(_ style: UIUserInterfaceStyle) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}
