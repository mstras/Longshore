import SwiftUI

struct ContainerTerminalView: View {
    @Environment(AppState.self) private var appState
    let container: DockerContainer

    @State private var stream: ExecStream?
    @State private var input = ""
    @State private var shell = "/bin/sh"
    @FocusState private var inputFocused: Bool

    private let shells = ["/bin/sh", "/bin/bash", "/bin/ash"]

    var body: some View {
        VStack(spacing: 0) {
            transcript
            Divider()
            inputBar
        }
        .background(Theme.Color.console)
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Shell", selection: $shell) {
                        ForEach(shells, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Clear", systemImage: "trash") { stream?.lines.removeAll() }
                    Button("Reconnect", systemImage: "arrow.clockwise") { restart() }
                } label: {
                    Image(systemName: "terminal")
                }
            }
        }
        .onAppear(perform: connect)
        .onDisappear { stream?.stop() }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(stream?.lines ?? []) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(color(for: line.kind))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(Theme.Spacing.md)
            }
            .onChange(of: stream?.lines.count ?? 0) {
                if let last = stream?.lines.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("$")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(Theme.Color.running)
            TextField("command", text: $input)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($inputFocused)
                .onSubmit(run)
            Button(action: run) {
                Image(systemName: "return")
            }
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            .tint(Theme.Color.accent)
        }
        .padding(Theme.Spacing.md)
        .background(Color(white: 0.08))
    }

    private func color(for kind: TerminalLine.Kind) -> Color {
        switch kind {
        case .output: return Color(white: 0.9)
        case .input:  return Theme.Color.accent
        case .system: return Theme.Color.stopped
        }
    }

    private func connect() {
        guard stream == nil, let client = appState.client else { return }
        let s = client.makeExecStream(containerID: container.id)
        stream = s
        s.start(shell: shell)
        inputFocused = true
    }

    private func restart() {
        stream?.stop()
        stream = nil
        connect()
    }

    private func run() {
        let cmd = input
        input = ""
        stream?.send(command: cmd)
    }
}
