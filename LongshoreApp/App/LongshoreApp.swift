import SwiftUI
import UIKit

@main
struct LongshoreApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var appState = AppState()
    @State private var appLock = AppLockManager.shared
    @AppStorage("longshore.appearance") private var appearanceRaw = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(appLock)
                .tint(Theme.Color.accent)
                .preferredColorScheme(appearance.colorScheme)
                .overlay {
                    if appLock.isLocked || appLock.isPrivacyObscured {
                        AppLockOverlayView(lockManager: appLock)
                    }
                }
                // preferredColorScheme styles SwiftUI views but does not set the
                // UIKit window's style, so navigation large titles and other
                // UIKit-drawn text stay in the *system* scheme and wash out when
                // the in-app toggle differs. Mirror the choice onto the windows.
                .onAppear { Self.applyWindowStyle(appearance.uiStyle) }
                .onChange(of: appearanceRaw) { _, _ in Self.applyWindowStyle(appearance.uiStyle) }
                .task {
                    await UpdateCoordinator.shared.verifyPendingOperations(
                        activeClient: appState.client,
                        isDemo: appState.isDemoMode
                    )
                    await OperationActivityManager.shared.endStaleActivities()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    appLock.handleScenePhaseChange(newPhase)
                    if newPhase == .background {
                        BackgroundRefreshManager.shared.scheduleIfEnabled()
                    } else if newPhase == .active {
                        Task {
                            await UpdateCoordinator.shared.verifyPendingOperations(
                                activeClient: appState.client,
                                isDemo: appState.isDemoMode
                            )
                        }
                    }
                }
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
        .backgroundTask(.appRefresh(BackgroundRefreshManager.taskIdentifier)) {
            await BackgroundRefreshManager.shared.handleBackgroundRefresh()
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
