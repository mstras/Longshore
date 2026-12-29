import ActivityKit
import WidgetKit
import SwiftUI

// MARK: - Palette (matches Longshore brand without colliding with StatusWidget)

private let amberTint = Color(red: 0.918, green: 0.647, blue: 0.235)
private let successTint = Color(red: 0.204, green: 0.827, blue: 0.604)
private let errorTint = Color(red: 0.937, green: 0.267, blue: 0.267)
private let bannerBackground = Color(red: 0.082, green: 0.094, blue: 0.118).opacity(0.92)

// MARK: - Live Activity Widget

struct OperationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OperationActivityAttributes.self) { context in
            OperationLockScreenView(context: context)
                .activityBackgroundTint(bannerBackground)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let tint = phaseTint(for: context.state.phase)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: phaseSymbol(for: context))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                        Text(context.attributes.serverName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    expandedTrailing(for: context, tint: tint)
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(context.attributes.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(context.attributes.environmentName)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }

                        Text(context.state.detail)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)

                        if let progress = progressValue(for: context) {
                            ProgressView(value: progress, total: 1.0)
                                .tint(tint)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: phaseSymbol(for: context))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            } compactTrailing: {
                compactTrailing(for: context, tint: tint)
            } minimal: {
                Image(systemName: minimalSymbol(for: context))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
    }

    @ViewBuilder
    private func expandedTrailing(
        for context: ActivityViewContext<OperationActivityAttributes>,
        tint: Color
    ) -> some View {
        switch context.state.phase {
        case .running:
            if let completed = context.state.completed, let total = context.state.total, total > 1 {
                Text("\(completed)/\(total)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
            } else {
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
            }
        case .succeeded:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                Text("Done")
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(successTint)
        case .failed:
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                Text("Failed")
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(errorTint)
        }
    }

    @ViewBuilder
    private func compactTrailing(
        for context: ActivityViewContext<OperationActivityAttributes>,
        tint: Color
    ) -> some View {
        switch context.state.phase {
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(successTint)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(errorTint)
        case .running:
            if let completed = context.state.completed, let total = context.state.total, total > 1 {
                Text("\(completed)/\(total)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
            } else {
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 40)
            }
        }
    }
}

// MARK: - Lock Screen / Banner View

private struct OperationLockScreenView: View {
    let context: ActivityViewContext<OperationActivityAttributes>

    private var tint: Color {
        phaseTint(for: context.state.phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Image(systemName: phaseSymbol(for: context))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(context.attributes.serverName) · \(context.attributes.environmentName)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                statusPill
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(context.state.detail)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)

                if let progress = progressValue(for: context) {
                    ProgressView(value: progress, total: 1.0)
                        .tint(tint)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var statusPill: some View {
        switch context.state.phase {
        case .running:
            HStack(spacing: 5) {
                if let completed = context.state.completed, let total = context.state.total, total > 1 {
                    Text("\(completed)/\(total)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                    Text("·")
                        .font(.caption2)
                        .opacity(0.65)
                }
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 40)
            }
            .foregroundStyle(amberTint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(amberTint.opacity(0.18), in: Capsule())

        case .succeeded:
            HStack(spacing: 4) {
                if let finishedAt = context.state.finishedAt {
                    Text("Done ✓ · \(elapsedText(from: context.attributes.startedAt, to: finishedAt))")
                } else {
                    Text("Done ✓")
                }
            }
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(successTint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(successTint.opacity(0.18), in: Capsule())

        case .failed:
            Text("Failed")
                .font(.caption2.weight(.bold))
                .foregroundStyle(errorTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(errorTint.opacity(0.18), in: Capsule())
        }
    }
}

// MARK: - Helpers

private func phaseTint(for phase: OperationPhase) -> Color {
    switch phase {
    case .running:   return amberTint
    case .succeeded: return successTint
    case .failed:    return errorTint
    }
}

private func phaseSymbol(for context: ActivityViewContext<OperationActivityAttributes>) -> String {
    switch context.state.phase {
    case .running:   return context.attributes.kind.symbolName
    case .succeeded: return "checkmark.circle.fill"
    case .failed:    return "xmark.circle.fill"
    }
}

private func minimalSymbol(for context: ActivityViewContext<OperationActivityAttributes>) -> String {
    switch context.state.phase {
    case .running:   return context.attributes.kind.symbolName
    case .succeeded: return "checkmark"
    case .failed:    return "exclamationmark"
    }
}

private func progressValue(for context: ActivityViewContext<OperationActivityAttributes>) -> Double? {
    switch context.state.phase {
    case .running:
        if let completed = context.state.completed, let total = context.state.total, total > 1 {
            return min(max(Double(completed), 0.0), Double(total)) / Double(total)
        }
        return nil
    case .succeeded:
        return 1.0
    case .failed:
        return nil
    }
}

private func elapsedText(from start: Date, to end: Date) -> String {
    let seconds = max(0, Int(end.timeIntervalSince(start).rounded()))
    if seconds < 60 {
        return "\(seconds)s"
    }
    let minutes = seconds / 60
    let remainder = seconds % 60
    return "\(minutes)m \(remainder)s"
}
