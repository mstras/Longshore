import SwiftUI

struct ContainerLogsView: View {
    @Environment(AppState.self) private var appState
    let container: DockerContainer

    @State private var stream: LogStream?
    @State private var level: LogLevel = .all
    @State private var autoScroll = true

    private var filteredLines: [LogLine] {
        guard let stream else { return [] }
        return stream.lines.filter { level.matches($0.text) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Level", selection: $level) {
                ForEach(LogLevel.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(Theme.Spacing.md)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredLines) { line in
                            Text(line.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(color(for: line.text))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                }
                .background(Theme.Color.console)
                .onChange(of: stream?.lines.count ?? 0) { _, _ in
                    if autoScroll, let last = filteredLines.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            if let stream, let error = stream.errorMessage {
                ErrorBanner(message: error).padding(Theme.Spacing.md)
            }
        }
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    if stream?.isConnected == true {
                        Circle().fill(Theme.Color.running).frame(width: 8, height: 8)
                    }
                    Toggle(isOn: $autoScroll) { Image(systemName: "arrow.down.to.line") }
                        .toggleStyle(.button)
                }
            }
        }
        .task {
            guard let client = appState.client else { return }
            let s = client.makeLogStream(containerID: container.id)
            self.stream = s
            s.start()
        }
        .onDisappear { stream?.stop() }
    }

    private func color(for line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("fatal") || lower.contains("panic") { return Theme.Color.error }
        if lower.contains("warn") { return Theme.Color.paused }
        if lower.contains("info") { return Theme.Color.running }
        // Light foreground so logs stay legible on the dark console in any theme.
        return Color(white: 0.82)
    }
}
