import WidgetKit
import SwiftUI
import UIKit

// MARK: - Timeline

struct LongshoreEntry: TimelineEntry {
    let date: Date
    let snapshot: LongshoreSnapshot
}

struct LongshoreProvider: TimelineProvider {
    func placeholder(in context: Context) -> LongshoreEntry {
        LongshoreEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (LongshoreEntry) -> Void) {
        completion(LongshoreEntry(date: Date(), snapshot: WidgetBridge.read() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LongshoreEntry>) -> Void) {
        let snapshot = WidgetBridge.read() ?? .placeholder
        let entry = LongshoreEntry(date: Date(), snapshot: snapshot)
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - Widget

struct LongshoreStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBridge.kind, provider: LongshoreProvider()) { entry in
            LongshoreWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Docker Status")
        .description("Running containers, resource load, and pending updates at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - Adaptive Widget Palette (Light & Dark Mode)

private func adaptiveColor(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
    Color(uiColor: UIColor { trait in
        let c = trait.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
    })
}

private let accent = adaptiveColor(light: (0.051, 0.659, 0.584), dark: (0.176, 0.878, 0.788))
private let accentInk = adaptiveColor(light: (1.0, 1.0, 1.0), dark: (0.016, 0.141, 0.125))
private let indigo = adaptiveColor(light: (0.357, 0.380, 0.902), dark: (0.545, 0.576, 0.973))
private let runningColor = adaptiveColor(light: (0.082, 0.639, 0.290), dark: (0.204, 0.827, 0.604))

struct LongshoreWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LongshoreEntry

    var body: some View {
        switch family {
        case .systemSmall:          small
        case .accessoryCircular:    lockCircular
        case .accessoryRectangular: lockRectangular
        default:                    medium
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill").foregroundStyle(accent)
                Text(entry.snapshot.serverName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let updates = entry.snapshot.updatesAvailable, updates > 0 {
                    Text("\(updates)↑")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(accentInk)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(accent, in: Capsule())
                }
            }
            Spacer(minLength: 0)
            Text("\(entry.snapshot.running)")
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(runningColor)
                .monospacedDigit()
            Text("running")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Label("\(entry.snapshot.stopped)", systemImage: "stop.fill")
                Label("\(entry.snapshot.images)", systemImage: "opticaldisc")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox.fill").foregroundStyle(accent)
                    Text(entry.snapshot.serverName)
                        .font(.subheadline.weight(.bold)).lineLimit(1)
                }
                if let env = entry.snapshot.environmentName {
                    Text(env)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(entry.snapshot.running)")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(runningColor)
                    .monospacedDigit()
                Text("of \(entry.snapshot.running + entry.snapshot.stopped) running")
                    .font(.caption2).foregroundStyle(.secondary)

                if let cpu = entry.snapshot.cpuFraction, let mem = entry.snapshot.memFraction {
                    HStack(spacing: 8) {
                        miniStat("CPU", value: cpu, tint: accent)
                        miniStat("RAM", value: mem, tint: indigo)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(entry.snapshot.top.prefix(4)) { c in
                    HStack(spacing: 7) {
                        Circle()
                            .fill(c.running ? runningColor : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(c.name)
                            .font(.caption.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                if let updates = entry.snapshot.updatesAvailable, updates > 0 {
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("\(updates) update\(updates == 1 ? "" : "s")")
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var lockCircular: some View {
        let total = max(entry.snapshot.running + entry.snapshot.stopped, 1)
        return Gauge(value: Double(entry.snapshot.running), in: 0...Double(total)) {
            Image(systemName: "shippingbox.fill")
        } currentValueLabel: {
            Text("\(entry.snapshot.running)")
                .font(.system(.body, design: .rounded).weight(.bold))
        }
        .gaugeStyle(.accessoryCircular)
    }

    private var lockRectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "shippingbox.fill")
                Text(entry.snapshot.serverName).font(.headline)
            }
            Text("\(entry.snapshot.running) of \(entry.snapshot.running + entry.snapshot.stopped) running")
                .font(.caption)
            if let cpu = entry.snapshot.cpuFraction, let mem = entry.snapshot.memFraction {
                Text("CPU \(Int(cpu * 100))% · RAM \(Int(mem * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func miniStat(_ label: String, value: Double, tint: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(tint).frame(width: 5, height: 5)
            Text("\(label) \(Int(value * 100))%")
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
