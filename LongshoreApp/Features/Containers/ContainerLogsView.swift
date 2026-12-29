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
                            Label("Copy Filtered Logs", systemImage: "doc.on.doc")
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
                }
            }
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
        ScrollViewReader { proxy in
            ScrollView(wrapLines ? .vertical : [.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if filteredLines.isEmpty {
                        Text(stream?.isConnected == true ? "Waiting for log lines…" : "No matching log lines.")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Theme.Color.stopped)
                            .padding(.top, 8)
                    } else {
                        ForEach(filteredLines) { line in
                            Text(line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(color(for: line.text))
                                .fixedSize(horizontal: !wrapLines, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                }
                .padding(14)
            }
            .background(Theme.Color.console)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(Theme.Color.border, lineWidth: 1)
            )
            .padding(.horizontal, hPad)
            .onChange(of: stream?.lines.count ?? 0) { _, _ in
                if autoScroll, let last = filteredLines.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func chipTint(for lvl: LogLevel) -> Color {
        switch lvl {
        case .error, .fatal: return Theme.Color.error
        case .warning:       return Theme.Color.paused
        case .info:          return Theme.Color.running
        default:             return Theme.Color.accent
        }
    }

    private func color(for line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("fatal") || lower.contains("panic") { return Theme.Color.error }
        if lower.contains("warn") { return Theme.Color.paused }
        if lower.contains("info") { return Theme.Color.running }
        return Color(white: 0.78)
    }
}
