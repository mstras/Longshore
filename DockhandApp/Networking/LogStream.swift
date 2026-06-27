import Foundation
import Observation

enum LogLevel: String, CaseIterable, Identifiable {
    case all, info, debug, warning, error, fatal, trace
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// Heuristic match against a raw log line.
    func matches(_ line: String) -> Bool {
        if self == .all { return true }
        let lower = line.lowercased()
        switch self {
        case .all:     return true
        case .info:    return lower.contains("info")
        case .debug:   return lower.contains("debug")
        case .warning: return lower.contains("warn")
        case .error:   return lower.contains("error") || lower.contains(" err ")
        case .fatal:   return lower.contains("fatal") || lower.contains("panic")
        case .trace:   return lower.contains("trace")
        }
    }
}

struct LogLine: Identifiable, Hashable {
    let id = UUID()
    let text: String
}

/// Streams container logs over a WebSocket. Falls back to demo lines when in demo mode.
/// Not `@MainActor`: it's created from a non-isolated factory on `APIClient`.
/// All observable-state mutations hop to the main actor internally.
@Observable
final class LogStream: @unchecked Sendable {
    private let server: Server
    private let path: String
    private let env: String
    private let token: String?
    private let isDemo: Bool

    private var task: URLSessionWebSocketTask?
    private var demoTimer: Timer?

    var lines: [LogLine] = []
    var isConnected = false
    var errorMessage: String?

    init(server: Server, path: String, env: String, token: String?, demo: Bool) {
        self.server = server
        self.path = path
        self.env = env
        self.token = token
        self.isDemo = demo
    }

    private var webSocketURL: URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        comps.path = path
        comps.queryItems = [URLQueryItem(name: "env", value: env)]
        return comps.url
    }

    func start() {
        guard !isDemo else { startDemo(); return }
        guard let url = webSocketURL else {
            errorMessage = "Invalid log stream URL."
            return
        }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let ws = URLSession.shared.webSocketTask(with: request)
        self.task = ws
        ws.resume()
        isConnected = true
        receive()
    }

    private func receive() {
        task?.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text): self.append(text)
                    case .data(let data):   self.append(String(data: data, encoding: .utf8) ?? "")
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

    private func append(_ text: String) {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            lines.append(LogLine(text: String(raw)))
        }
        if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
    }

    func stop() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        demoTimer?.invalidate()
        demoTimer = nil
        isConnected = false
    }

    // MARK: Demo

    private func startDemo() {
        isConnected = true
        let samples = [
            "[info] server listening on :8080",
            "[info] connected to database pool (size=10)",
            "[debug] GET /api/health 200 1ms",
            "[warn] cache miss for key user:42",
            "[info] background sync completed in 312ms",
            "[error] upstream timeout, retrying (1/3)",
            "[info] request /api/containers 200 8ms"
        ]
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.append(samples.randomElement()!)
            }
        }
    }
}
