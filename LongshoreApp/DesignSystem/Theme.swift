import SwiftUI

// MARK: - Design Tokens

enum Theme {
    enum Color {
        static let accent      = SwiftUI.Color("AccentColor")
        static let background   = SwiftUI.Color(.systemGroupedBackground)
        static let surface      = SwiftUI.Color(.secondarySystemGroupedBackground)
        static let surfaceRaised = SwiftUI.Color(.tertiarySystemGroupedBackground)

        static let running  = SwiftUI.Color(red: 0.20, green: 0.78, blue: 0.45)
        static let paused   = SwiftUI.Color(red: 0.98, green: 0.74, blue: 0.18)
        static let stopped  = SwiftUI.Color(red: 0.56, green: 0.60, blue: 0.66)
        static let error    = SwiftUI.Color(red: 0.95, green: 0.30, blue: 0.30)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 8
        static let md: CGFloat = 14
        static let lg: CGFloat = 20
    }
}

// MARK: - Reusable Components

/// A rounded "card" container used throughout the app.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.lg
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }
}

/// Coloured dot + label describing a Docker resource state.
struct StatusBadge: View {
    let state: ContainerState

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Circle()
                .fill(state.color)
                .frame(width: 8, height: 8)
            Text(state.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

/// A compact metric tile (used on the dashboard).
struct MetricTile: View {
    let title: String
    let value: String
    var systemImage: String
    var tint: Color = Theme.Color.accent

    var body: some View {
        Card(padding: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A thin progress bar used for CPU / memory usage.
struct UsageBar: View {
    let fraction: Double      // 0...1
    var tint: Color = Theme.Color.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
        }
        .frame(height: 6)
    }
}

/// Generic empty-state placeholder.
struct EmptyStateView: View {
    let title: String
    let message: String
    var systemImage: String = "tray"

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        }
    }
}
