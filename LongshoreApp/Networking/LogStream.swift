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

/// Streams container logs over either:
/// - Dockhand HTTP SSE (`text/event-stream`) at `/api/containers/{id}/logs?env=N&follow=true`
/// - Docker Engine / Portainer HTTP byte stream (`stdout=1&stderr=1&follow=1&tail=200`),
///   handling both TTY raw lines and Docker's 8-byte multiplexed frame header format.
@Observable
final class LogStream: @unchecked Sendable {
    enum Transport: Sendable {
        case dockhandSSE(path: String, env: String, token: String?)
        case dockerStream(
            logsURL: URL,
            inspectURL: URL?,
            headersProvider: @Sendable () async throws -> [String: String],
            clientIdentityData: Data?,
            clientIdentityPassphrase: String?
        )
    }

    private let server: Server
    private let transport: Transport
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
        self.transport = .dockhandSSE(path: path, env: env, token: token)
        self.isDemo = demo
    }

    init(
        server: Server,
        logsURL: URL,
        inspectURL: URL? = nil,
        headersProvider: @escaping @Sendable () async throws -> [String: String] = { [:] },
        clientIdentityData: Data? = nil,
        clientIdentityPassphrase: String? = nil,
        demo: Bool = false
    ) {
        self.server = server
        self.transport = .dockerStream(
            logsURL: logsURL,
            inspectURL: inspectURL,
            headersProvider: headersProvider,
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase
        )
        self.isDemo = demo
    }

    deinit {
        streamTask?.cancel()
        demoTimer?.invalidate()
        session?.invalidateAndCancel()
    }

    private func makeSession(clientIdentityData: Data? = nil, clientIdentityPassphrase: String? = nil) -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 0
        config.timeoutIntervalForResource = 0
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = .shared
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return NetworkSession.make(
            config,
            server: server,
            clientIdentityData: clientIdentityData,
            clientIdentityPassphrase: clientIdentityPassphrase
        )
    }

    private func dockhandStreamURL(path: String, env: String) -> URL? {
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

        switch transport {
        case .dockhandSSE(let path, let env, let token):
            guard let url = dockhandStreamURL(path: path, env: env) else {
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
            streamTask = Task { [weak self] in await self?.consumeDockhandSSE(request, using: s) }

        case .dockerStream(let logsURL, let inspectURL, let headersProvider, let identityData, let passphrase):
            let s = makeSession(clientIdentityData: identityData, clientIdentityPassphrase: passphrase)
            self.session = s
            streamTask = Task { [weak self] in
                await self?.consumeDockerStream(
                    logsURL: logsURL,
                    inspectURL: inspectURL,
                    headersProvider: headersProvider,
                    using: s
                )
            }
        }
    }

    // MARK: Dockhand SSE

    private func consumeDockhandSSE(_ request: URLRequest, using session: URLSession) async {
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

    // MARK: Docker Engine / Portainer HTTP stream (raw TTY or 8-byte multiplexed)

    private func consumeDockerStream(
        logsURL: URL,
        inspectURL: URL?,
        headersProvider: @Sendable () async throws -> [String: String],
        using session: URLSession
    ) async {
        do {
            let headers = try await headersProvider()

            // Probe container inspect to determine whether output is raw TTY or multiplexed.
            var isTTY = false
            if let inspectURL {
                var inspectReq = URLRequest(url: inspectURL)
                inspectReq.timeoutInterval = 10
                inspectReq.setValue("application/json", forHTTPHeaderField: "Accept")
                for (k, v) in headers { inspectReq.setValue(v, forHTTPHeaderField: k) }
                if let (data, resp) = try? await session.data(for: inspectReq),
                   let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                   let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let config = root["Config"] as? [String: Any] {
                    isTTY = (config["Tty"] as? Bool) ?? false
                }
            }

            if Task.isCancelled { return }

            var request = URLRequest(url: logsURL)
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }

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

            if isTTY {
                for try await raw in bytes.lines {
                    if Task.isCancelled { break }
                    guard !raw.isEmpty else { continue }
                    await MainActor.run { self.append(raw) }
                }
            } else {
                try await consumeMultiplexed(bytes)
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

    private func consumeMultiplexed(_ bytes: URLSession.AsyncBytes) async throws {
        var iterator = bytes.makeAsyncIterator()
        var streamBuffers: [UInt8: String] = [:]
        var fallbackToRaw = false
        var rawBuffer = Data()

        while !Task.isCancelled {
            if fallbackToRaw {
                guard let byte = try await iterator.next() else { break }
                rawBuffer.append(byte)
                if byte == 0x0A { // '\n'
                    let line = String(decoding: rawBuffer, as: UTF8.self)
                    rawBuffer.removeAll(keepingCapacity: true)
                    await MainActor.run { self.append(line) }
                }
                continue
            }

            guard let header = try await Self.readExact(8, from: &iterator) else { break }
            let streamType = header[0]
            let payloadSize = (UInt32(header[4]) << 24)
                | (UInt32(header[5]) << 16)
                | (UInt32(header[6]) << 8)
                | UInt32(header[7])

            let validHeader = streamType <= 2
                && header[1] == 0 && header[2] == 0 && header[3] == 0
                && payloadSize <= 16_777_216

            guard validHeader else {
                // Proxy or daemon stripped the multiplexed header — decode as raw text lines.
                fallbackToRaw = true
                rawBuffer.append(contentsOf: header)
                if let nlIndex = rawBuffer.lastIndex(of: 0x0A) {
                    let complete = rawBuffer[...nlIndex]
                    let remainder = Data(rawBuffer[rawBuffer.index(after: nlIndex)...])
                    let text = String(decoding: complete, as: UTF8.self)
                    rawBuffer = remainder
                    await MainActor.run { self.append(text) }
                }
                continue
            }

            guard payloadSize > 0 else { continue }
            guard let payload = try await Self.readExact(Int(payloadSize), from: &iterator) else { break }
            let chunk = String(decoding: payload, as: UTF8.self)
            let combined = (streamBuffers[streamType] ?? "") + chunk
            let segments = combined.split(separator: "\n", omittingEmptySubsequences: false)
            if combined.hasSuffix("\n") {
                streamBuffers[streamType] = ""
                let fullText = segments.dropLast().joined(separator: "\n")
                if !fullText.isEmpty {
                    await MainActor.run { self.append(fullText) }
                }
            } else if let last = segments.last {
                streamBuffers[streamType] = String(last)
                if segments.count > 1 {
                    let fullText = segments.dropLast().joined(separator: "\n")
                    if !fullText.isEmpty {
                        await MainActor.run { self.append(fullText) }
                    }
                }
            }
        }

        // Flush any trailing partial buffers on clean EOF.
        for leftover in streamBuffers.values where !leftover.isEmpty {
            await MainActor.run { self.append(leftover) }
        }
        if !rawBuffer.isEmpty {
            let tail = String(decoding: rawBuffer, as: UTF8.self)
            await MainActor.run { self.append(tail) }
        }
    }

    private static func readExact(
        _ count: Int,
        from iterator: inout URLSession.AsyncBytes.AsyncIterator
    ) async throws -> [UInt8]? {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(count)
        while buffer.count < count {
            guard let byte = try await iterator.next() else {
                return buffer.isEmpty ? nil : buffer
            }
            buffer.append(byte)
        }
        return buffer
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
