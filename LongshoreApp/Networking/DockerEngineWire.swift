import Foundation

/// Shared Docker Engine API v1.43+ wire helpers used by both `DockerEngineBackend`
/// and `PortainerBackend` (which proxies Docker calls under `/api/endpoints/{id}/docker`).
enum DockerEngineWire {
    static func buildURL(
        base: URL,
        pathPrefix: String = "",
        path: String,
        query: [URLQueryItem] = []
    ) throws -> URL {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        let basePath = comps.percentEncodedPath
        let trimmedBase = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        let normalizedPrefix: String
        if pathPrefix.isEmpty {
            normalizedPrefix = ""
        } else {
            let p = pathPrefix.hasPrefix("/") ? pathPrefix : "/" + pathPrefix
            normalizedPrefix = p.hasSuffix("/") ? String(p.dropLast()) : p
        }
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        comps.percentEncodedPath = trimmedBase + normalizedPrefix + normalizedPath
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else {
            throw APIError.invalidURL
        }
        return url
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            decoder.dateDecodingStrategy = .iso8601
            if let value = try? decoder.decode(T.self, from: data) {
                return value
            }
            throw APIError.decoding(String(describing: error))
        }
    }

    // MARK: Stats

    static func parseStats(from data: Data) throws -> ContainerStats {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("Invalid stats JSON.")
        }

        let cpuStats = root["cpu_stats"] as? [String: Any] ?? [:]
        let precpuStats = root["precpu_stats"] as? [String: Any] ?? [:]
        let cpuUsage = cpuStats["cpu_usage"] as? [String: Any] ?? [:]
        let precpuUsage = precpuStats["cpu_usage"] as? [String: Any] ?? [:]

        let cpuTotal = number(cpuUsage["total_usage"])
        let precpuTotal = number(precpuUsage["total_usage"])
        let systemTotal = number(cpuStats["system_cpu_usage"])
        let presystemTotal = number(precpuStats["system_cpu_usage"])

        let onlineCPUs = Int(number(cpuStats["online_cpus"]))
        let perCPUCount = (cpuUsage["percpu_usage"] as? [Any])?.count ?? 0
        let cpuCount = max(onlineCPUs > 0 ? onlineCPUs : perCPUCount, 1)

        let cpuDelta = cpuTotal - precpuTotal
        let systemDelta = systemTotal - presystemTotal
        let cpuPercent: Double
        if cpuDelta > 0 && systemDelta > 0 {
            cpuPercent = (cpuDelta / systemDelta) * Double(cpuCount) * 100.0
        } else {
            cpuPercent = 0
        }

        let memStats = root["memory_stats"] as? [String: Any] ?? [:]
        let rawUsage = number(memStats["usage"])
        let memLimit = number(memStats["limit"])
        let detailedStats = memStats["stats"] as? [String: Any] ?? [:]
        let cache: Double
        if let v = optionalNumber(detailedStats["inactive_file"]) {
            cache = v
        } else if let v = optionalNumber(detailedStats["total_inactive_file"]) {
            cache = v
        } else if let v = optionalNumber(detailedStats["cache"]) {
            cache = v
        } else {
            cache = 0
        }
        let memUsage = max(0, rawUsage - cache)

        var netRx: Double?
        var netTx: Double?
        if let networks = root["networks"] as? [String: [String: Any]], !networks.isEmpty {
            var rxSum = 0.0
            var txSum = 0.0
            for net in networks.values {
                rxSum += number(net["rx_bytes"])
                txSum += number(net["tx_bytes"])
            }
            netRx = rxSum
            netTx = txSum
        }

        var blkRead: Double?
        var blkWrite: Double?
        if let blkio = root["blkio_stats"] as? [String: Any],
           let entries = blkio["io_service_bytes_recursive"] as? [[String: Any]],
           !entries.isEmpty {
            var readSum = 0.0
            var writeSum = 0.0
            for entry in entries {
                let op = (entry["op"] as? String)?.lowercased() ?? ""
                let value = number(entry["value"])
                if op == "read" { readSum += value }
                else if op == "write" { writeSum += value }
            }
            blkRead = readSum
            blkWrite = writeSum
        }

        return ContainerStats(
            cpuPercent: cpuPercent,
            memUsageBytes: memUsage,
            memoryRawBytes: rawUsage,
            memoryCacheBytes: cache,
            memLimitBytes: memLimit,
            networkRxBytes: netRx,
            networkTxBytes: netTx,
            blockReadBytes: blkRead,
            blockWriteBytes: blkWrite
        )
    }

    // MARK: Volumes

    static func parseVolumes(from data: Data) throws -> [DockerVolume] {
        if let wrapper = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           wrapper.keys.contains("Volumes") {
            guard let list = wrapper["Volumes"], !(list is NSNull) else {
                return []
            }
            let listData = try JSONSerialization.data(withJSONObject: list)
            return try decode([DockerVolume].self, from: listData)
        }
        return try decode([DockerVolume].self, from: data)
    }

    // MARK: Container create & actions

    static func createContainerBody(for spec: ContainerSpec) throws -> Data {
        var exposedPorts: [String: Any] = [:]
        var portBindings: [String: Any] = [:]
        for p in spec.ports {
            let containerPort = p.container.trimmingCharacters(in: .whitespaces)
            guard !containerPort.isEmpty else { continue }
            let key = "\(containerPort)/\(p.proto)"
            exposedPorts[key] = [String: Any]()
            let hostPort = p.host.trimmingCharacters(in: .whitespaces)
            if !hostPort.isEmpty {
                portBindings[key] = [["HostPort": hostPort]]
            } else {
                portBindings[key] = [["HostPort": ""]]
            }
        }

        let binds = spec.volumes
            .map { (source: $0.source.trimmingCharacters(in: .whitespaces), target: $0.target.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.source.isEmpty && !$0.target.isEmpty }
            .map { "\($0.source):\($0.target)" }

        let envList = spec.env
            .filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { "\($0.key.trimmingCharacters(in: .whitespaces))=\($0.value)" }

        let hostConfig: [String: Any] = [
            "RestartPolicy": ["Name": spec.restartPolicy.rawValue],
            "PortBindings": portBindings,
            "Binds": binds
        ]

        let payload: [String: Any] = [
            "Image": spec.image.trimmingCharacters(in: .whitespaces),
            "Env": envList,
            "ExposedPorts": exposedPorts,
            "HostConfig": hostConfig
        ]

        return try JSONSerialization.data(withJSONObject: payload)
    }

    static func containerActionEndpoint(
        pathPrefix: String = "",
        id: String,
        action: ContainerAction
    ) -> (pathPrefix: String, path: String, method: String, query: [URLQueryItem]) {
        let encoded = Endpoint.seg(id)
        if action == .remove {
            return (pathPrefix, "/containers/\(encoded)", "DELETE", [URLQueryItem(name: "force", value: "true")])
        }
        return (pathPrefix, "/containers/\(encoded)/\(action.rawValue)", "POST", [])
    }

    // MARK: Images

    /// Splits an image reference into `(fromImage, tag)` while preserving registry
    /// ports (e.g. `localhost:5000/app:v2`) and digests (`repo@sha256:...`).
    static func splitImageReference(_ reference: String) -> (fromImage: String, tag: String?) {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") {
            return (trimmed, nil)
        }
        let lastSlash = trimmed.lastIndex(of: "/")
        let lastColon = trimmed.lastIndex(of: ":")
        if let colon = lastColon, lastSlash == nil || colon > lastSlash! {
            let repo = String(trimmed[..<colon])
            let tag = String(trimmed[trimmed.index(after: colon)...])
            if !repo.isEmpty && !tag.isEmpty {
                return (repo, tag)
            }
        }
        return (trimmed, nil)
    }

    /// Scans the newline-delimited JSON stream returned by `POST /images/create`
    /// and throws if Docker reported an error object.
    static func checkPullStreamError(in data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { return }
        for line in text.split(whereSeparator: \.isNewline) {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let error = obj["error"] as? String, !error.isEmpty {
                throw APIError.http(500, error)
            }
            if let detail = obj["errorDetail"] as? [String: Any],
               let msg = detail["message"] as? String, !msg.isEmpty {
                throw APIError.http(500, msg)
            }
        }
    }

    // MARK: Prune & Errors

    static func parsePruneSummary(from data: Data) -> PruneSummary {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return PruneSummary(reclaimedBytes: 0, removedCount: 0)
        }
        let bytes = number(obj["SpaceReclaimed"] ?? obj["spaceReclaimed"] ?? obj["reclaimed"])
        let arrayKeys = ["ContainersDeleted", "ImagesDeleted", "VolumesDeleted", "NetworksDeleted", "deleted"]
        var count = 0
        var sawArray = false
        for key in arrayKeys {
            if let arr = obj[key] as? [Any] {
                count += arr.count
                sawArray = true
            }
        }
        if !sawArray {
            count = Int(number(obj["count"]))
        }
        return PruneSummary(reclaimedBytes: bytes, removedCount: count)
    }

    static func extractErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = obj["message"] as? String, !msg.isEmpty {
                if let details = obj["details"] as? String, !details.isEmpty, details != msg {
                    return "\(msg) (\(details))"
                }
                return msg
            }
            if let err = obj["error"] as? String, !err.isEmpty {
                return err
            }
            if let details = obj["details"] as? String, !details.isEmpty {
                return details
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return String(raw.prefix(200))
    }

    // MARK: Private numeric helpers

    private static func number(_ value: Any?) -> Double {
        optionalNumber(value) ?? 0
    }

    private static func optionalNumber(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let u = value as? UInt64 { return Double(u) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }
}
