import SwiftUI
import UIKit

struct ContainerLogsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let container: DockerContainer

    @State private var stream: LogStream?
    @State private var level: LogLevel = .all
    @State private var searchText = ""
    @State private var autoScroll = true
    @State private var wrapLines = true
    @State private var toastMessage: String?
    @FocusState private var searchFocused: Bool

    private var hPad: CGFloat {
        Theme.Layout.horizontalPadding(for: horizontalSizeClass)
    }

    private var filteredLines: [LogLine] {
        guard let stream else { return [] }
        return stream.lines.filter { line in
            let matchesLevel = level.matches(line.text)
            let matchesQuery = searchText.isEmpty || line.text.localizedCaseInsensitiveContains(searchText)
            return matchesLevel && matchesQuery
        }
    }

    private func count(for lvl: LogLevel) -> Int {
        guard let stream else { return 0 }
        if lvl == .all { return stream.lines.count }
        return stream.lines.filter { lvl.matches($0.text) }.count
    }

    private var exportText: String {
        filteredLines.map(\.text).joined(separator: "\n")
    }

    private var fullBufferText: String {
        (stream?.lines ?? []).map(\.text).joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            filterChipsBar
            searchBar
            consoleView

            if let stream, let error = stream.errorMessage {
                ErrorBanner(message: error) { stream.start() }
                    .padding(.horizontal, hPad)
            }
        }
        .padding(.bottom, Theme.Spacing.md)
        .background(ScreenBackground())
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Logs").font(.subheadline.weight(.bold))
                    Text(container.displayName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: Theme.Spacing.sm) {
                    liveBadge
                    Button {
                        UIPasteboard.general.string = exportText
                        Haptics.notify(.success)
                        toastMessage = "Copied \(filteredLines.count) lines"
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(filteredLines.isEmpty)
                    .hoverEffect(.highlight)
                    .accessibilityLabel("Copy all visible logs")
                    Menu {
                        Button {
                            stream?.isPaused.toggle()
                        } label: {
                            Label(stream?.isPaused == true ? "Resume Stream" : "Pause Stream",
                                  systemImage: stream?.isPaused == true ? "play.fill" : "pause.fill")
                        }
                        Toggle("Auto-scroll", isOn: $autoScroll)
                        Toggle("Wrap lines", isOn: $wrapLines)
                        Divider()
                        Button {
                            UIPasteboard.general.string = exportText
                            Haptics.notify(.success)
                            toastMessage = "Copied \(filteredLines.count) lines"
                        } label: {
                            Label("Copy All Visible Logs", systemImage: "doc.on.doc")
                        }
                        .disabled(filteredLines.isEmpty)
                        if let total = stream?.lines.count, total != filteredLines.count {
                            Button {
                                UIPasteboard.general.string = fullBufferText
                                Haptics.notify(.success)
                                toastMessage = "Copied \(total) lines"
                            } label: {
                                Label("Copy Full Buffer (\(total))", systemImage: "doc.on.doc.fill")
                            }
                        }
                        if !filteredLines.isEmpty {
                            ShareLink(item: exportText) {
                                Label("Share Logs", systemImage: "square.and.arrow.up")
                            }
                        }
                        Divider()
                        Button("Reconnect", systemImage: "arrow.clockwise") { stream?.start() }
                        Button("Clear Buffer", systemImage: "trash", role: .destructive) { stream?.clear() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .hoverEffect(.highlight)
                }
            }
            .plainToolbarChrome()
        }
        .toast($toastMessage)
        .task {
            guard let client = appState.client else { return }
            let s = client.makeLogStream(containerID: container.id)
            self.stream = s
            s.start()
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            searchFocused = true
        }
        .onChange(of: appState.refreshTrigger) { _, _ in
            stream?.start()
        }
        .onDisappear { stream?.stop() }
    }

    @ViewBuilder
    private var liveBadge: some View {
        if stream?.isPaused == true {
            Button { stream?.isPaused = false } label: {
                StatusPill(text: "PAUSED", color: Theme.Color.paused)
            }
            .buttonStyle(.plain)
        } else if stream?.isConnected == true {
            Button { stream?.isPaused = true } label: {
                StatusPill(text: "LIVE", color: Theme.Color.running)
            }
            .buttonStyle(.plain)
        } else {
            StatusPill(text: "OFF", color: Theme.Color.stopped)
        }
    }

    private var filterChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(LogLevel.allCases) { lvl in
                    let c = count(for: lvl)
                    FilterChip(
                        title: lvl.label,
                        count: c > 0 ? c : nil,
                        isSelected: level == lvl,
                        tint: chipTint(for: lvl)
                    ) {
                        level = lvl
                    }
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, Theme.Spacing.xs)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter log output…", text: $searchText)
                .font(.caption.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(Theme.Color.border, lineWidth: 1)
        )
        .padding(.horizontal, hPad)
    }

    private var consoleView: some View {
        Group {
            if filteredLines.isEmpty {
                ScrollView {
                    Text(stream?.isConnected == true ? "Waiting for log lines…" : "No matching log lines.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.Color.stopped)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            } else {
                SelectableLogTextView(
                    lines: filteredLines,
                    wrapLines: wrapLines,
                    autoScroll: autoScroll
                )
            }
        }
        .background(Theme.Color.console)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Color.border, lineWidth: 1)
        )
        .padding(.horizontal, hPad)
    }

    private func chipTint(for lvl: LogLevel) -> Color {
        switch lvl {
        case .error, .fatal: return Theme.Color.error
        case .warning:       return Theme.Color.paused
        case .info:          return Theme.Color.running
        default:             return Theme.Color.accent
        }
    }
}

// MARK: - Performant Selectable Log View

/// Read-only `UITextView` that renders the visible log buffer as a single
/// attributed document so users can freely highlight across lines and copy,
/// while preserving selection when new lines stream in.
private struct SelectableLogTextView: UIViewRepresentable {
    let lines: [LogLine]
    let wrapLines: Bool
    let autoScroll: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.backgroundColor = .clear
        tv.overrideUserInterfaceStyle = .dark
        tv.indicatorStyle = .white
        tv.dataDetectorTypes = []
        tv.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.lineBreakMode = wrapLines ? .byCharWrapping : .byClipping
        tv.textContainer.widthTracksTextView = wrapLines
        if !wrapLines {
            tv.textContainer.size = CGSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
        }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let coord = context.coordinator
        let wrapChanged = coord.lastWrapLines != wrapLines
        if wrapChanged {
            coord.lastWrapLines = wrapLines
            tv.textContainer.widthTracksTextView = wrapLines
            tv.textContainer.lineBreakMode = wrapLines ? .byCharWrapping : .byClipping
            if wrapLines {
                tv.textContainer.size = CGSize(width: max(tv.bounds.width, 100), height: CGFloat.greatestFiniteMagnitude)
            } else {
                tv.textContainer.size = CGSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
            }
        }

        let firstID = lines.first?.id
        let lastID = lines.last?.id
        let contentChanged = coord.lastCount != lines.count
            || coord.lastFirstID != firstID
            || coord.lastLastID != lastID

        guard contentChanged else { return }
        // Don't blow away an active text selection while live logs arrive.
        if tv.selectedRange.length > 0 && !wrapChanged {
            return
        }

        coord.lastCount = lines.count
        coord.lastFirstID = firstID
        coord.lastLastID = lastID

        let attr = Self.buildAttributedText(from: lines)
        let savedOffset = tv.contentOffset
        tv.attributedText = attr

        if autoScroll && !lines.isEmpty {
            let endRange = NSRange(location: max(0, attr.length - 1), length: 1)
            tv.scrollRangeToVisible(endRange)
        } else {
            tv.setContentOffset(savedOffset, animated: false)
        }
    }

    private static func buildAttributedText(from lines: [LogLine]) -> NSAttributedString {
        let font = UIFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4

        let errorColor = UIColor(Theme.Color.error)
        let warnColor = UIColor(Theme.Color.paused)
        let infoColor = UIColor(Theme.Color.running)
        let defaultColor = UIColor(white: 0.78, alpha: 1)

        let result = NSMutableAttributedString()
        for (idx, line) in lines.enumerated() {
            let lower = line.text.lowercased()
            let color: UIColor
            if lower.contains("error") || lower.contains("fatal") || lower.contains("panic") {
                color = errorColor
            } else if lower.contains("warn") {
                color = warnColor
            } else if lower.contains("info") {
                color = infoColor
            } else {
                color = defaultColor
            }
            let suffix = idx < lines.count - 1 ? "\n" : ""
            result.append(NSAttributedString(
                string: line.text + suffix,
                attributes: [
                    .font: font,
                    .foregroundColor: color,
                    .paragraphStyle: paragraph
                ]
            ))
        }
        return result
    }

    final class Coordinator {
        var lastCount = -1
        var lastFirstID: UUID?
        var lastLastID: UUID?
        var lastWrapLines: Bool?
    }
}
