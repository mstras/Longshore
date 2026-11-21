import SwiftUI
import UIKit

// MARK: - Color helpers

extension Color {
    /// A color that resolves to a different value in light and dark mode, so it
    /// follows the system appearance automatically.
    init(light: UInt32, dark: UInt32) {
        self = Color(uiColor: UIColor { trait in
            UIColor(rgb: trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red:   CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue:  CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Design Tokens

enum Theme {
    enum Color {
        /// System tint (asset, teal) — used for the global accent and active states.
        static let accent  = SwiftUI.Color("AccentColor")
        /// Pale accent wash behind pills, banners and the selected environment.
        static let accentSoft = SwiftUI.Color(light: 0xE2F6F2, dark: 0x12201F)
        /// Secondary hue (memory, images) so two series read apart at a glance.
        static let indigo  = SwiftUI.Color(light: 0x5B61E6, dark: 0x818CF8)

        static let background    = SwiftUI.Color(light: 0xEEF1F5, dark: 0x0A0D10)
        static let surface       = SwiftUI.Color(light: 0xFFFFFF, dark: 0x141A20)
        static let surfaceRaised = SwiftUI.Color(light: 0xF2F5F8, dark: 0x1A222A)
        static let console       = SwiftUI.Color(light: 0x0E1317, dark: 0x05080A)

        /// Hairline border that defines cards in both themes.
        static let border = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.07)
                : UIColor(white: 0.08, alpha: 0.10)
        })
        /// Neutral track behind progress bars / rings.
        static let track = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.08)
                : UIColor(white: 0.08, alpha: 0.09)
        })

        static let running = SwiftUI.Color(light: 0x15A34A, dark: 0x34D399)
        static let paused  = SwiftUI.Color(light: 0xCA7A04, dark: 0xFBBF24)
        static let stopped = SwiftUI.Color(light: 0x64748B, dark: 0x647587)
        static let error   = SwiftUI.Color(light: 0xDC5050, dark: 0xF87171)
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
        static let md: CGFloat = 12
        static let card: CGFloat = 18
        static let lg: CGFloat = 20
    }
}

// MARK: - Reusable Components

/// A rounded, hairline-bordered "card" container used throughout the app.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.lg
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(Theme.Color.border, lineWidth: 1)
            )
    }
}

/// Small coloured dot for a resource state.
struct StatusDot: View {
    let state: ContainerState
    var size: CGFloat = 8
    var body: some View { Circle().fill(state.color).frame(width: size, height: size) }
}

/// Coloured dot + label describing a Docker resource state.
struct StatusBadge: View {
    let state: ContainerState

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            StatusDot(state: state)
            Text(state.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

/// Small rounded tag. `filled` paints the tint as the background.
struct Pill: View {
    let text: String
    var tint: Color = Theme.Color.accent
    var filled = false
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .bold)) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .foregroundStyle(filled ? Color.white : tint)
        .background(filled ? tint : tint.opacity(0.16))
        .clipShape(Capsule())
    }
}

/// Uppercase section label.
struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

/// A compact metric tile (used on the dashboard).
struct MetricTile: View {
    let title: String
    let value: String
    var systemImage: String
    var tint: Color = Theme.Color.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: systemImage)
                .font(.callout)
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.border, lineWidth: 1)
        )
    }
}

/// A circular gauge for CPU / memory load.
struct UsageRing: View {
    let fraction: Double      // 0...1
    let label: String
    let value: String
    var tint: Color = Theme.Color.accent
    var size: CGFloat = 92

    var body: some View {
        ZStack {
            Circle().stroke(Theme.Color.track, lineWidth: 10)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text(value)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// A thin progress bar used for CPU / memory usage.
struct UsageBar: View {
    let fraction: Double      // 0...1
    var tint: Color = Theme.Color.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Color.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
        }
        .frame(height: 7)
    }
}

/// Square icon+label button used for the container action grid.
struct IconActionButton: View {
    let label: String
    let systemImage: String
    var tint: Color = Theme.Color.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 17))
                Text(label).font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .foregroundStyle(tint)
            .background(Theme.Color.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(Theme.Color.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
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
