import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Launch intent

/// Tapping the Control Center control opens the app.
struct OpenDockhandIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Dockhand"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult { .result() }
}

// MARK: - Control value provider

@available(iOS 18.0, *)
struct DockhandControlProvider: ControlValueProvider {
    var previewValue: Int { DockhandSnapshot.placeholder.running }

    func currentValue() async throws -> Int {
        WidgetBridge.read()?.running ?? 0
    }
}

// MARK: - Control widget

@available(iOS 18.0, *)
struct DockhandControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "pro.dockhand.ios.control.status",
            provider: DockhandControlProvider()
        ) { running in
            ControlWidgetButton(action: OpenDockhandIntent()) {
                Label("\(running) running", systemImage: "shippingbox.fill")
            }
        }
        .displayName("Dockhand Status")
        .description("Open Dockhand and see how many containers are running.")
    }
}
