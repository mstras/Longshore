import SwiftUI

struct ContainerTerminalView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let container: DockerContainer

    @State private var stream: ExecStream?
    @State private var input = ""
    @State private var shell = "/bin/sh"
    @State private var historyIndex: Int?
    @State private var toastMessage: String?
    @FocusState private var inputFocused: Bool

    private let shells = ["/bin/sh", "/bin/bash", "/bin/ash"]
    private let quickCommands = ["ls -la", "ps", "df -h", "env", "clear"]
    private var hPad: CGFloat {
        Theme.Layout.horizontalPadding(for: horizontalSizeClass)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            transcript
            if let stream, let error = stream.errorMessage {
                ErrorBanner(message: error) { restart() }
                    .padding(.horizontal, hPad)
            }
            if appState.isReadOnly {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.Color.paused)
                    Text("Read-only mode is on — terminal input is disabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.Color.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(Theme.Color.border, lineWidth: 1)
                )
                .padding(.horizontal, hPad)
            } else {
                quickKeyBar
                inputBar
            }
        }
        .padding(.bottom, Theme.Spacing.sm)
        .background(ScreenBackground())
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toastMessage)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Terminal").font(.subheadline.weight(.bold))
                    Text("\(container.displayName) · \(shell)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Shell", selection: $shell) {
                        ForEach(shells, id: \.self) { Text($0).tag($0) }
                    }
                    Divider()
                    Button("Clear", systemImage: "trash") { stream?.lines.removeAll() }
                    Button("Reconnect", systemImage: "arrow.clockwise") { restart() }
                } label: {
                    Image(systemName: "terminal")
                }
            }
            .plainToolbarChrome()
        }
        .onAppear(perform: connect)
        .onChange(of: shell) { _, _ in restart() }
        .onChange(of: appState.refreshTrigger) { _, _ in restart() }
        .onDisappear { stream?.stop() }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(stream?.lines ?? []) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(color(for: line.kind))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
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
            .padding(.top, Theme.Spacing.xs)
            .onChange(of: stream?.lines.count ?? 0) {
                if let last = stream?.lines.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    /// Mobile-friendly shortcut bar for control keys, command history, and common diagnostics.
    private var quickKeyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyChip("Ctrl+C", tint: Theme.Color.error) {
                    guard !appState.isReadOnly else {
                        toastMessage = AppState.readOnlyMessage
                        return
                    }
                    Haptics.impact(.medium)
                    stream?.sendControl("\u{03}", echo: "^C")
                }
                keyChip("Tab") {
                    guard !appState.isReadOnly else {
                        toastMessage = AppState.readOnlyMessage
                        return
                    }
                    stream?.sendControl("\t")
                }
                keyChip("↑") { stepHistory(direction: -1) }
                keyChip("↓") { stepHistory(direction: 1) }

                Divider().frame(height: 16).padding(.horizontal, 2)

                ForEach(quickCommands, id: \.self) { cmd in
                    keyChip(cmd) {
                        guard !appState.isReadOnly else {
                            toastMessage = AppState.readOnlyMessage
                            return
                        }
                        Haptics.selection()
                        stream?.send(command: cmd)
                    }
                }
            }
            .padding(.horizontal, hPad)
        }
    }

    private func keyChip(_ label: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.Color.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.Color.border, lineWidth: 1)
                )
        }
        .buttonStyle(ScalePressButtonStyle())
        .hoverEffect(.highlight)
    }

    private var inputBar: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("$")
                .font(.system(.body, design: .monospaced).weight(.bold))
                .foregroundStyle(Theme.Color.running)
            TextField("command", text: $input)
                .font(.system(.subheadline, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($inputFocused)
                .onSubmit(run)
            Button(action: run) {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.title3)
            }
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            .tint(Theme.Color.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(Theme.Color.border, lineWidth: 1)
        )
        .padding(.horizontal, hPad)
    }

    private func color(for kind: TerminalLine.Kind) -> Color {
        switch kind {
        case .output: return Color(white: 0.88)
        case .input:  return Theme.Color.accent
        case .system: return Theme.Color.stopped
        }
    }

    private func stepHistory(direction: Int) {
        guard let history = stream?.commandHistory, !history.isEmpty else { return }
        Haptics.selection()
        if let current = historyIndex {
            let next = current + direction
            if next < 0 {
                historyIndex = 0
                input = history[0]
            } else if next >= history.count {
                historyIndex = nil
                input = ""
            } else {
                historyIndex = next
                input = history[next]
            }
        } else if direction < 0 {
            historyIndex = history.count - 1
            input = history[history.count - 1]
        }
    }

    private func connect() {
        guard stream == nil, let client = appState.client else { return }
        let s = client.makeExecStream(containerID: container.id)
        stream = s
        s.start(shell: shell)
        if !appState.isReadOnly {
            inputFocused = true
        }
    }

    private func restart() {
        stream?.stop()
        stream = nil
        connect()
    }

    private func run() {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        let cmd = input
        input = ""
        historyIndex = nil
        stream?.send(command: cmd)
    }
}
