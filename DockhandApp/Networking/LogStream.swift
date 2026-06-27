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

/// Streams container logs over Server-Sent Events (SSE).
///
/// Dockhand serves logs as an HTTP `text/event-stream` (not a WebSocket) at
/// `/api/containers/{id}/logs?env=N&follow=true`, using Docker's logs API with
/// `follow=true`. We consume it with `URLSession.bytes(for:)` and parse the
/// `data:` lines. The session cookie is sent automatically for auth.
///
/// Not `@MainActor`: created from a non-isolated factory on `APIClient`.
/// Observable-state mutations hop to the main actor internally.
@Observable
final class LogStream: @unchecked Sendable {
    private let server: Server
    private let path: String
    private let env: String
    private let token: String?
    private let isDemo: Bool

    private let session: URLSession
    private var streamTask: Task<Void, Never>?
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

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 0          // streaming: no request timeout
        config.timeoutIntervalForResource = 0
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if server.allowInsecureTLS {
            self.session = URLSession(configuration: config, delegate: InsecureTLSDelegate(), delegateQueue: nil)
        } else {
            self.session = URLSession(configuration: config)
        }
    }

    /// HTTP(S) URL for the SSE stream (note: http/https, not ws/wss).
    private var streamURL: URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.path = (comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path) + path
        comps.queryItems = [
            URLQueryItem(name: "env", value: env),
            URLQueryItem(name: "follow", value: "true"),
            URLQueryItem(name: "tail", value: "200")
        ]
        return comps.url
    }

    func start() {
        guard !isDemo else { startDemo(); return }
        guard let url = streamURL else {
            errorMessage = "Invalid log stream URL."
            return
        }
        var request = URLRequest(url: url)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        isConnected = true
        streamTask = Task { [weak self] in await self?.consume(request) }
    }

    private func consume(_ request: URLRequest) async {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                await MainActor.run {
                    self.isConnected = false
                    self.errorMessage = http.statusCode == 401 || http.statusCode == 403
                        ? "Not authorized to view logs."
                        : "Log stream failed (\(http.statusCode))."
                }
                return
            }
            for try await raw in bytes.lines {
                if Task.isCancelled { break }
                guard let payload = Self.ssePayload(raw) else { continue }
                await MainActor.run { self.append(payload) }
            }
        } catch {
            if !Task.isCancelled {
                await MainActor.run {
                    self.isConnected = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Extracts the text from an SSE line. Handles `data: <text>` frames and
    /// JSON payloads like `{"line":"…"}` / `{"message":"…"}`; ignores
    /// `event:` / `id:` / comment / blank lines.
    private static func ssePayload(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let body = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if body.isEmpty { return nil }
        if body.hasPrefix("{"), let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (obj["line"] ?? obj["message"] ?? obj["log"] ?? obj["text"]) as? String ?? body
        }
        return body
    }

    private func append(_ text: String) {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            lines.append(LogLine(text: String(raw)))
        }
        if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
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
