import WidgetKit
import SwiftUI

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
        // Refresh roughly every 15 minutes; the app also pushes updates on launch.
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
        .description("Running containers and host overview at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Views

private let accent = Color(red: 0.16, green: 0.71, blue: 0.66)
private let runningColor = Color(red: 0.20, green: 0.78, blue: 0.45)

struct LongshoreWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LongshoreEntry

    var body: some View {
        switch family {
        case .systemSmall: small
        default:           medium
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill").foregroundStyle(accent)
                Text(entry.snapshot.serverName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
            }
            Spacer(minLength: 0)
            Text("\(entry.snapshot.running)")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(runningColor)
            Text("running")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Label("\(entry.snapshot.stopped)", systemImage: "stop.fill")
                Label("\(entry.snapshot.images)", systemImage: "opticaldisc")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox.fill").foregroundStyle(accent)
                    Text(entry.snapshot.serverName)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("\(entry.snapshot.running)")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(runningColor)
                Text("of \(entry.snapshot.running + entry.snapshot.stopped) running")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(entry.snapshot.top.prefix(4)) { c in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(c.running ? runningColor : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(c.name)
                            .font(.caption).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
