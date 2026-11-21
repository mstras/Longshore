import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Launch intent

/// Tapping the Control Center control opens the app.
struct OpenLongshoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Longshore"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult { .result() }
}

// MARK: - Control value provider

@available(iOS 18.0, *)
struct LongshoreControlProvider: ControlValueProvider {
    var previewValue: Int { LongshoreSnapshot.placeholder.running }

    func currentValue() async throws -> Int {
        WidgetBridge.read()?.running ?? 0
    }
}

// MARK: - Control widget

@available(iOS 18.0, *)
struct LongshoreControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "pro.longshore.ios.control.status",
            provider: LongshoreControlProvider()
        ) { running in
            ControlWidgetButton(action: OpenLongshoreIntent()) {
                Label("\(running) running", systemImage: "shippingbox.fill")
            }
        }
        .displayName("Longshore Status")
        .description("Open Longshore and see how many containers are running.")
    }
}
