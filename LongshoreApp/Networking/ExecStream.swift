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
/// shell output in, writes typed commands and control signals back out, and
/// tracks command history for quick recall on mobile.
@Observable
final class ExecStream: @unchecked Sendable {
    private let server: Server
    private let path: String
    private let env: String
    private let token: String?
    private let isDemo: Bool

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    var lines: [TerminalLine] = []
    var commandHistory: [String] = []
    var isConnected = false
    var errorMessage: String?

    init(server: Server, path: String, env: String, token: String?, demo: Bool) {
        self.server = server
        self.path = path
        self.env = env
        self.token = token
        self.isDemo = demo
    }

    deinit {
        task?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        return NetworkSession.make(config, server: server)
    }

    private var webSocketURL: URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = (comps.scheme?.lowercased() == "https") ? "wss" : "ws"
        // Preserve any reverse-proxy subpath on `server.baseURL`.
        let basePath = comps.percentEncodedPath
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        comps.percentEncodedPath = trimmed + path
        comps.queryItems = [URLQueryItem(name: "env", value: env)]
        return comps.url
    }

    // MARK: Lifecycle

    func start(shell: String = "/bin/sh") {
        stop()
        errorMessage = nil
        guard !isDemo else { startDemo(shell: shell); return }
        guard let url = webSocketURL else {
            errorMessage = "Invalid terminal URL."
            return
        }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let s = makeSession()
        self.session = s
        let ws = s.webSocketTask(with: request)
        self.task = ws
        ws.resume()
        isConnected = true
        append("Connected — \(shell)", kind: .system)
        sendRaw(payload: ["type": "start", "cmd": shell, "tty": true])
        receive()
    }

    func send(command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if commandHistory.last != trimmed {
            commandHistory.append(trimmed)
            if commandHistory.count > 50 { commandHistory.removeFirst() }
        }
        if trimmed == "clear" {
            lines.removeAll()
            if !isDemo { sendRaw(payload: ["type": "stdin", "data": "clear\n"]) }
            return
        }
        append("$ \(trimmed)", kind: .input)
        guard !isDemo else { demoRespond(to: trimmed); return }
        sendRaw(payload: ["type": "stdin", "data": trimmed + "\n"])
    }

    /// Sends a raw control sequence (e.g. Ctrl+C `\u{03}`, Tab `\t`).
    func sendControl(_ sequence: String, echo: String? = nil) {
        if let echo { append(echo, kind: .system) }
        guard !isDemo else { return }
        sendRaw(payload: ["type": "stdin", "data": sequence])
    }

    func stop() {
        if task != nil {
            sendRaw(payload: ["type": "close"])
        }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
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
                    guard self.task != nil else { return }
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Accepts either raw text or a `{ "data": "..." }` JSON frame, stripping ANSI escapes.
    private func handleIncoming(_ text: String) {
        let raw: String
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = obj["data"] as? String {
            raw = payload
        } else {
            raw = text
        }
        append(ANSISanitizer.strip(raw), kind: .output)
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

    private func startDemo(shell: String) {
        isConnected = true
        append("Connected — \(shell) (demo)", kind: .system)
        append("Try: ls -la, whoami, ps, df -h, env, cat /etc/os-release", kind: .system)
    }

    private func demoRespond(to command: String) {
        let cmd = command.split(separator: " ").first.map(String.init) ?? ""
        let response: String
        switch cmd {
        case "ls":
            response = command.contains("-l")
                ? "drwxr-xr-x  1 root root 4096 Dec 16 12:04 app\ndrwxr-xr-x  1 root root 4096 Dec 14 08:11 config\ndrwxr-xr-x  1 root root 4096 Dec 16 14:30 data"
                : "app  bin  config  data  etc  lib  proc  run  srv  tmp  usr  var"
        case "whoami":
            response = "root"
        case "pwd":
            response = "/app"
        case "ps":
            response = "PID   USER     TIME  COMMAND\n  1   root     0:04  /usr/local/bin/entrypoint\n 23   root     0:11  ocis server"
        case "df":
            response = "Filesystem      Size  Used Avail Use% Mounted on\noverlay         450G  142G  285G  34% /\n/dev/nvme0n1p2  1.8T  612G  1.1T  36% /data"
        case "env":
            response = "TZ=America/New_York\nOCIS_URL=https://cloud.homelab.lan\nLOG_LEVEL=info"
        case "cat":
            response = command.contains("os-release")
                ? "PRETTY_NAME=\"Debian GNU/Linux 12 (bookworm)\"\nID=debian\nVERSION_ID=\"12\""
                : "cat: \(command.dropFirst(4)): No such file or directory"
        case "echo":
            response = String(command.dropFirst(5))
        case "uname":
            response = "Linux 6.6.15-homelab x86_64 GNU/Linux"
        case "exit":
            response = "logout"
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                self.stop()
            }
        default:
            response = "sh: \(cmd): command not found"
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(110))
            self.append(response, kind: .output)
        }
    }
}
