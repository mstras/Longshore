import Foundation
import Observation

/// A line of terminal output, tagged by origin so the UI can style input echoes
/// differently from server output.
struct TerminalLine: Identifiable, Hashable {
    enum Kind { case output, input, system }
    let id = UUID()
    let text: String
    let kind: Kind
}

/// Drives an interactive exec ("terminal") session over a WebSocket: streams
/// shell output in, and writes typed commands back out. Falls back to a small
/// simulated shell in demo mode so the screen is explorable offline.
///
/// Not `@MainActor`: created from a non-isolated factory on `APIClient`.
/// Observable-state mutations hop to the main actor internally.
@Observable
final class ExecStream: @unchecked Sendable {
    private let server: Server
    private let path: String
    private let env: String
    private let token: String?
    private let isDemo: Bool

    private let session: URLSession
    private var task: URLSessionWebSocketTask?

    var lines: [TerminalLine] = []
    var isConnected = false
    var errorMessage: String?

    init(server: Server, path: String, env: String, token: String?, demo: Bool) {
        self.server = server
        self.path = path
        self.env = env
        self.token = token
        self.isDemo = demo

        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        if server.allowInsecureTLS {
            self.session = URLSession(configuration: config, delegate: InsecureTLSDelegate(), delegateQueue: nil)
        } else {
            self.session = URLSession(configuration: config)
        }
    }

    private var webSocketURL: URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        comps.path = path
        comps.queryItems = [URLQueryItem(name: "env", value: env)]
        return comps.url
    }

    // MARK: Lifecycle

    func start(shell: String = "/bin/sh") {
        guard !isDemo else { startDemo(); return }
        guard let url = webSocketURL else {
            errorMessage = "Invalid terminal URL."
            return
        }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let ws = session.webSocketTask(with: request)
        self.task = ws
        ws.resume()
        isConnected = true
        append("Connected — starting \(shell)", kind: .system)
        // Many backends expect an initial JSON frame selecting the shell/TTY.
        sendRaw(payload: ["type": "start", "cmd": shell, "tty": true])
        receive()
    }

    func send(command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        append("$ \(trimmed)", kind: .input)
        guard !isDemo else { demoRespond(to: trimmed); return }
        sendRaw(payload: ["type": "stdin", "data": trimmed + "\n"])
    }

    func stop() {
        sendRaw(payload: ["type": "close"])
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        isConnected = false
    }

    // MARK: WebSocket plumbing

    private func sendRaw(payload: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] error in
            if let error {
                Task { @MainActor in self?.errorMessage = error.localizedDescription }
            }
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text): self.handleIncoming(text)
                    case .data(let data):   self.handleIncoming(String(data: data, encoding: .utf8) ?? "")
                    @unknown default: break
                    }
                    self.receive()
                case .failure(let error):
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Accepts either raw text or a `{ "data": "..." }` JSON frame.
    private func handleIncoming(_ text: String) {
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = obj["data"] as? String {
            append(payload, kind: .output)
        } else {
            append(text, kind: .output)
        }
    }

    private func append(_ text: String, kind: TerminalLine.Kind) {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(raw)
            if s.isEmpty && kind == .output { continue }
            lines.append(TerminalLine(text: s, kind: kind))
        }
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
    }

    // MARK: Demo shell

    private func startDemo() {
        isConnected = true
        append("Connected to demo container (simulated shell)", kind: .system)
        append("Type a command — try: ls, whoami, cat /etc/os-release, ps", kind: .system)
    }

    private func demoRespond(to command: String) {
        let response: String
        switch command.split(separator: " ").first.map(String.init) ?? "" {
        case "ls":
            response = "bin   data  etc   lib   proc  run   srv   tmp   usr   var"
        case "whoami":
            response = "root"
        case "pwd":
            response = "/app"
        case "ps":
            response = "PID   USER     TIME  COMMAND\n  1   root     0:04  /usr/local/bin/entrypoint\n 23   root     0:11  node server.js"
        case "cat":
            response = command.contains("os-release")
                ? "PRETTY_NAME=\"Debian GNU/Linux 12 (bookworm)\"\nID=debian\nVERSION_ID=\"12\""
                : "cat: \(command.dropFirst(4)): No such file or directory"
        case "echo":
            response = String(command.dropFirst(5))
        case "uname":
            response = "Linux 6.1.0-homelab x86_64 GNU/Linux"
        case "exit":
            response = "logout"
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                self.stop()
            }
        default:
            response = "sh: \(command.split(separator: " ").first.map(String.init) ?? command): command not found"
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            self.append(response, kind: .output)
        }
    }
}
