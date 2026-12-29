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

// MARK: - Appearance Preference

enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light:  return "Light"
        case .dark:   return "Dark"
        case .system: return "System"
        }
    }
    var systemImage: String {
        switch self {
        case .light:  return "sun.max.fill"
        case .dark:   return "moon.stars.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark:   return .dark
        case .light:  return .light
        }
    }
    /// UIKit equivalent, for forcing the window's style so nav bars / large
    /// titles follow the in-app appearance toggle (not just SwiftUI content).
    var uiStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .dark:   return .dark
        case .light:  return .light
        }
    }
}

// MARK: - Haptics

enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}

// MARK: - Design Tokens

enum Theme {
    enum Color {
        /// System tint (asset, amber-orange) — used for the global accent and active states.
        static let accent       = SwiftUI.Color("AccentColor")
        /// High-contrast ink rendered on top of filled accent pills/buttons.
        static let accentInk    = SwiftUI.Color(light: 0xFFFFFF, dark: 0x1A1206)
        /// Pale accent wash behind pills, banners and the selected environment.
        static let accentSoft   = SwiftUI.Color(light: 0xF6ECD9, dark: 0x211808)
        /// Subtle accent hairline border.
        static let accentBorder = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.918, green: 0.647, blue: 0.235, alpha: 0.28)
                : UIColor(red: 0.706, green: 0.439, blue: 0.106, alpha: 0.28)
        })
        /// Secondary hue (memory, images) so two series read apart at a glance.
        static let indigo       = SwiftUI.Color(light: 0x5B61E6, dark: 0x8B93F8)

        static let background    = SwiftUI.Color(light: 0xF5F1E9, dark: 0x0E0F11)
        static let backgroundTop = SwiftUI.Color(light: 0xFFFDF8, dark: 0x15161A)
        static let surface       = SwiftUI.Color(light: 0xFFFDF8, dark: 0x1B1C21)
        static let surfaceRaised = SwiftUI.Color(light: 0xF3EEE4, dark: 0x22242A)
        static let console       = SwiftUI.Color(light: 0x1F1B16, dark: 0x08090B)

        /// Hairline border that defines cards in both themes.
        static let border = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.07)
                : UIColor(red: 0.157, green: 0.118, blue: 0.039, alpha: 0.08)
        })
        /// Slightly stronger border for elevated cards and badges.
        static let borderStrong = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.11)
                : UIColor(red: 0.157, green: 0.118, blue: 0.039, alpha: 0.14)
        })
        /// Soft ambient elevation shadow used in Light Mode only.
        static let cardShadow = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? .clear
                : UIColor(red: 0.157, green: 0.118, blue: 0.039, alpha: 0.05)
        })
        /// Neutral track behind progress bars / rings.
        static let track = SwiftUI.Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.09)
                : UIColor(red: 0.157, green: 0.118, blue: 0.039, alpha: 0.08)
        })

        static let running = SwiftUI.Color(light: 0x15A34A, dark: 0x34D39A)
        static let paused  = SwiftUI.Color(light: 0xCA7A04, dark: 0xFBBF24)
        static let stopped = SwiftUI.Color(light: 0x64748B, dark: 0x6B7785)
        static let error   = SwiftUI.Color(light: 0xDC5050, dark: 0xF8716F)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 10
        static let md: CGFloat = 13
        static let card: CGFloat = 18
        static let lg: CGFloat = 20
    }

    enum Layout {
        static let readableMaxWidth: CGFloat = 760
        static let dashboardMaxWidth: CGFloat = 1160

        static func horizontalPadding(for sizeClass: UserInterfaceSizeClass?) -> CGFloat {
            sizeClass == .regular ? Spacing.xl : Spacing.lg
        }
    }
}

// MARK: - Adaptive Width & Pointer Hover Helpers

/// Constrains detail / long-form content to a comfortable reading measure on
/// regular width while leaving compact iPhone layouts untouched.
struct ReadableContentModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var maxWidth: CGFloat

    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular {
            content
                .frame(maxWidth: maxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            content
        }
    }
}

extension View {
    func readableWidth(_ maxWidth: CGFloat = Theme.Layout.readableMaxWidth) -> some View {
        modifier(ReadableContentModifier(maxWidth: maxWidth))
    }

    func pointerHover(cornerRadius: CGFloat = Theme.Radius.card) -> some View {
        self
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .hoverEffect(.highlight)
    }
}

extension ToolbarContent {
    /// Removes the outer Liquid Glass capsule background added around toolbar
    /// items on iOS 26 so custom pills and icon clusters render flat without
    /// nested pill-inside-pill chrome. No-op on iOS 17–18.
    @ToolbarContentBuilder
    func plainToolbarChrome() -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - App Brand Icon

/// Displays the compiled primary app icon from the bundle so Settings / About
/// and onboarding always stay in sync with `AppIcon.appiconset`.
struct AppBrandIcon: View {
    var size: CGFloat = 72
    var cornerRadius: CGFloat = 16

    private var iconImage: UIImage? {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
            if let files = primary["CFBundleIconFiles"] as? [String],
               let name = files.last,
               let image = UIImage(named: name) {
                return image
            }
            if let iconName = primary["CFBundleIconName"] as? String,
               let image = UIImage(named: iconName) {
                return image
            }
        }
        return UIImage(named: "AppIcon60x60") ?? UIImage(named: "AppIcon")
    }

    var body: some View {
        Group {
            if let image = iconImage {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ZStack {
                    Theme.Color.accentSoft
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(Theme.Color.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Theme.Color.borderStrong, lineWidth: 1)
        )
        .shadow(color: Theme.Color.cardShadow, radius: 10, x: 0, y: 4)
    }
}

// MARK: - Indeterminate Progress Bar

/// Smooth sliding linear progress bar for long-running operations where the
/// backend does not report granular per-step percentages.
struct IndeterminateProgressBar: View {
    var tint: Color = Theme.Color.accent
    var height: CGFloat = 5
    @State private var animate = false

    var body: some View {
        GeometryReader { geo in
            let barWidth = max(geo.size.width * 0.36, 44)
            let travel = max(0, geo.size.width - barWidth)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.Color.track)
                Capsule()
                    .fill(tint)
                    .frame(width: barWidth)
                    .offset(x: animate ? travel : 0)
            }
        }
        .frame(height: height)
        .clipped()
        .onAppear {
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                animate = true
            }
        }
    }
}

// MARK: - Ambient Screen Background

struct ScreenBackground: View {
    var body: some View {
        ZStack(alignment: .top) {
            Theme.Color.background
            RadialGradient(
                colors: [Theme.Color.backgroundTop, Theme.Color.background.opacity(0)],
                center: .top,
                startRadius: 10,
                endRadius: 340
            )
            .frame(height: 360)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Reusable Components

/// A rounded, hairline-bordered "card" container used throughout the app.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.lg
    var background: Color = Theme.Color.surface
    var border: Color = Theme.Color.border
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(border, lineWidth: 1)
            )
            .shadow(color: Theme.Color.cardShadow, radius: 10, x: 0, y: 3)
    }
}

/// Hairline horizontal divider aligned cleanly inside grouped cards.
struct HairlineDivider: View {
    var inset: CGFloat = 0
    var body: some View {
        Rectangle()
            .fill(Theme.Color.border)
            .frame(height: 1)
            .padding(.horizontal, inset)
    }
}

/// Small coloured dot for a resource state.
struct StatusDot: View {
    let state: ContainerState
    var size: CGFloat = 9
    var body: some View {
        Circle()
            .fill(state.color)
            .frame(width: size, height: size)
    }
}

/// Coloured dot + label describing a Docker resource state.
struct StatusBadge: View {
    let state: ContainerState

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(state: state, size: 7)
            Text(state.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

/// Framed capsule status badge (e.g. header of ContainerDetailView or LIVE indicator).
struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.14))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: 1))
    }
}

/// Small rounded tag. `filled` paints the tint as the background with high-contrast ink.
struct Pill: View {
    let text: String
    var tint: Color = Theme.Color.accent
    var filled = false
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .bold))
        .tracking(0.3)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(filled ? Theme.Color.accentInk : tint)
        .background(filled ? tint : tint.opacity(0.16))
        .clipShape(Capsule())
    }
}

/// Uppercase section label with optional trailing accessory.
struct SectionHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    init(title: String, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.title = title
        self.accessory = accessory
    }

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            Spacer()
            accessory()
        }
        .padding(.horizontal, 2)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(title: String) {
        self.title = title
        self.accessory = { EmptyView() }
    }
}

/// Compact 4-up metric tile (Dashboard KPI strip).
struct MetricTile: View {
    let title: String
    let value: String
    var systemImage: String
    var tint: Color = Theme.Color.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 12)
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.border, lineWidth: 1)
        )
        .shadow(color: Theme.Color.cardShadow, radius: 10, x: 0, y: 3)
    }
}

/// Circular gauge for CPU / memory load with smooth animation.
struct UsageRing: View {
    let fraction: Double      // 0...1
    let label: String
    let value: String
    var subtitle: String?
    var tint: Color = Theme.Color.accent
    var size: CGFloat = 104

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Theme.Color.track, lineWidth: 11)
                Circle()
                    .trim(from: 0, to: max(0.008, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.55, dampingFraction: 0.82), value: fraction)
                VStack(spacing: 1) {
                    Text(value)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text(label.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)

            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Thin progress bar used for CPU / memory usage with smooth animation.
struct UsageBar: View {
    let fraction: Double      // 0...1
    var tint: Color = Theme.Color.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Color.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(fraction > 0 ? 6 : 0, min(1, fraction) * geo.size.width))
                    .animation(.easeOut(duration: 0.35), value: fraction)
            }
        }
        .frame(height: 8)
    }
}

/// Smooth mini area/line sparkline for live container telemetry.
struct Sparkline: View {
    let samples: [Double]    // normalized 0...1
    var tint: Color = Theme.Color.accent

    var body: some View {
        GeometryReader { geo in
            let pts = normalizedPoints(in: geo.size)
            if pts.count >= 2 {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: pts.first!.x, y: geo.size.height))
                        for p in pts { path.addLine(to: p) }
                        path.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.28), tint.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        path.move(to: pts[0])
                        for p in pts.dropFirst() { path.addLine(to: p) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard samples.count >= 2 else { return [] }
        let peak = max(samples.max() ?? 1, 0.05)
        let stepX = size.width / CGFloat(samples.count - 1)
        return samples.enumerated().map { idx, val in
            let clamped = max(0, min(1, val / peak))
            let y = size.height - (CGFloat(clamped) * (size.height - 4)) - 2
            return CGPoint(x: CGFloat(idx) * stepX, y: y)
        }
    }
}

/// Tactile button style with subtle scale feedback on press.
struct ScalePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Square icon+label button used for the container action bar.
struct IconActionButton: View {
    let label: String
    let systemImage: String
    var tint: Color = Theme.Color.accent
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .foregroundStyle(isDisabled ? Theme.Color.stopped : tint)
            .background(Theme.Color.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(Theme.Color.border, lineWidth: 1)
            )
        }
        .buttonStyle(ScalePressButtonStyle())
        .hoverEffect(.highlight)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }
}

/// Selectable filter chip with optional count badge.
struct FilterChip: View {
    let title: String
    var count: Int?
    let isSelected: Bool
    var tint: Color = Theme.Color.accent
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.semibold))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(isSelected ? Theme.Color.accentInk.opacity(0.18) : Theme.Color.track)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Theme.Color.accentInk : .secondary)
            .background(isSelected ? tint : Theme.Color.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Theme.Color.border, lineWidth: 1)
            )
        }
        .buttonStyle(ScalePressButtonStyle())
        .hoverEffect(.highlight)
    }
}

/// Generic empty-state placeholder.
struct EmptyStateView: View {
    let title: String
    let message: String
    var systemImage: String = "tray"
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// Key/value metadata row.
struct InfoRow: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: Theme.Spacing.sm)
            Text(value)
                .font(monospaced ? .subheadline.monospaced().weight(.medium) : .subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
}

/// Inline error callout with an optional retry button.
struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
            Text(message)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Retry", action: retry)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(Theme.Color.error)
                    .controlSize(.mini)
            }
        }
        .foregroundStyle(Theme.Color.error)
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Color.error.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(Theme.Color.error.opacity(0.25), lineWidth: 1)
        )
    }
}

/// Floating auto-dismissing toast overlay that resets its timer whenever `message` changes.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let msg = message {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.Color.accent)
                    Text(msg)
                        .font(.footnote.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Theme.Color.borderStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                .padding(.bottom, Theme.Spacing.md)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: msg) {
                    try? await Task.sleep(for: .seconds(2.4))
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if message == msg { message = nil }
                    }
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}

/// Tactile 3-way Light / Dark / System appearance switcher card.
struct AppearanceSwitcher: View {
    @Binding var selection: String

    private var current: AppAppearance {
        AppAppearance(rawValue: selection) ?? .system
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppAppearance.allCases) { mode in
                let isSelected = current == mode
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        selection = mode.rawValue
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                        Text(mode.label)
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .foregroundStyle(isSelected ? Theme.Color.accent : .secondary)
                    .background(isSelected ? Theme.Color.accentSoft : Theme.Color.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                            .stroke(isSelected ? Theme.Color.accentBorder : Theme.Color.border, lineWidth: isSelected ? 1.5 : 1)
                    )
                }
                .buttonStyle(ScalePressButtonStyle())
                .hoverEffect(.highlight)
            }
        }
    }
}

/// Compact toolbar menu for instant Light / Dark / System switching.
struct AppearanceMenuButton: View {
    @AppStorage("longshore.appearance") private var appearanceRaw = AppAppearance.system.rawValue

    private var current: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        Menu {
            Section("Appearance") {
                ForEach(AppAppearance.allCases) { mode in
                    Button {
                        Haptics.selection()
                        appearanceRaw = mode.rawValue
                    } label: {
                        Label(mode.label, systemImage: current == mode ? "checkmark" : mode.systemImage)
                    }
                }
            }
        } label: {
            Image(systemName: current.systemImage)
                .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Appearance: \(current.label)")
    }
}
