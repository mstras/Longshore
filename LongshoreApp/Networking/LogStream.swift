import Foundation
import Observation

enum LogLevel: String, CaseIterable, Identifiable {
    case all, error, warning, info, debug, fatal, trace
    var id: String { rawValue }
    var label: String {
        switch self {
        case .warning: return "Warn"
        default:       return rawValue.capitalized
        }
    }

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
    let receivedAt: Date

    init(text: String, receivedAt: Date = Date()) {
        self.text = text
        self.receivedAt = receivedAt
    }
}

/// Streams container logs over Server-Sent Events (SSE).
///
/// Dockhand serves logs as an HTTP `text/event-stream` at
/// `/api/containers/{id}/logs?env=N&follow=true`. We consume it with
/// `URLSession.bytes(for:)`, strip ANSI escapes, and support pause/resume.
@Observable
final class LogStream: @unchecked Sendable {
    private let server: Server
    private let path: String
    private let env: String
    private let token: String?
    private let isDemo: Bool

    private var session: URLSession?
    private var streamTask: Task<Void, Never>?
    private var demoTimer: Timer?
    private var pausedBuffer: [LogLine] = []

    var lines: [LogLine] = []
    var isConnected = false
    var isPaused = false {
        didSet {
            if !isPaused && !pausedBuffer.isEmpty {
                lines.append(contentsOf: pausedBuffer)
                pausedBuffer.removeAll()
                trimBuffer()
            }
        }
    }
    var errorMessage: String?

    init(server: Server, path: String, env: String, token: String?, demo: Bool) {
        self.server = server
        self.path = path
        self.env = env
        self.token = token
        self.isDemo = demo
    }

    deinit {
        streamTask?.cancel()
        demoTimer?.invalidate()
        session?.invalidateAndCancel()
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 0
        config.timeoutIntervalForResource = 0
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return NetworkSession.make(config, server: server)
    }

    private var streamURL: URL? {
        guard let base = server.baseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let basePath = comps.percentEncodedPath
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        comps.percentEncodedPath = trimmed + path
        comps.queryItems = [
            URLQueryItem(name: "env", value: env),
            URLQueryItem(name: "follow", value: "true"),
            URLQueryItem(name: "tail", value: "250")
        ]
        return comps.url
    }

    func start() {
        stop()
        errorMessage = nil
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
        let s = makeSession()
        self.session = s
        streamTask = Task { [weak self] in await self?.consume(request, using: s) }
    }

    private func consume(_ request: URLRequest, using session: URLSession) async {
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
            await MainActor.run { self.isConnected = true }

            let isEventStream = (response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Type")?
                .lowercased()
                .contains("text/event-stream") ?? true

            for try await raw in bytes.lines {
                if Task.isCancelled { break }
                let payload: String?
                if isEventStream {
                    payload = Self.ssePayload(raw)
                } else {
                    payload = raw.isEmpty ? nil : raw
                }
                guard let payload else { continue }
                await MainActor.run { self.append(payload) }
            }
            await MainActor.run { self.isConnected = false }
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
        let cleaned = ANSISanitizer.strip(text)
        let incoming = cleaned
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { LogLine(text: String($0)) }
        guard !incoming.isEmpty else { return }

        if isPaused {
            pausedBuffer.append(contentsOf: incoming)
            if pausedBuffer.count > 1000 { pausedBuffer.removeFirst(pausedBuffer.count - 1000) }
            return
        }
        lines.append(contentsOf: incoming)
        trimBuffer()
    }

    private func trimBuffer() {
        if lines.count > 2500 { lines.removeFirst(lines.count - 2500) }
    }

    func clear() {
        lines.removeAll()
        pausedBuffer.removeAll()
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        demoTimer?.invalidate()
        demoTimer = nil
        session?.invalidateAndCancel()
        session = nil
        isConnected = false
    }

    // MARK: Demo

    private func startDemo() {
        isConnected = true
        let initial = [
            "[info] server listening on :9200",
            "[info] connected to nats cluster (3 nodes)",
            "[debug] GET /graph/v1.0/me 200 1ms",
            "[warn] token cache miss for user:42",
            "[info] background reconcile completed in 312ms",
            "[error] upstream timeout on storage-02, retrying (1/3)",
            "[info] GET /status 200 8ms"
        ]
        for entry in initial { append(entry) }

        let samples = [
            "[debug] heartbeat ok (rtt=0.8ms)",
            "[info] flushed 14 telemetry metrics",
            "[warn] slow query detected (240ms)",
            "[info] session refreshed for client ios-17",
            "[debug] connection reused :5264",
            "[error] upstream timeout, retrying (1/3)",
            "[info] GET /health 200 1ms"
        ]
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.append(samples.randomElement()!)
            }
        }
    }
}
