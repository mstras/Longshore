import Foundation

/// Bundled data used by demo mode and SwiftUI previews so the whole app is
/// explorable without configuring a real server.
enum SampleData {
    static let server = Server(name: "Homelab", urlString: "https://demo.local", authMethod: .apiToken)

    static let environments: [DockerEnvironment] = [
        .init(id: "1", name: "Local", status: "up", type: "local",
              hostname: "homeserv", runningContainers: 9),
        .init(id: "2", name: "NAS (Hawser)", status: "up", type: "hawser",
              hostname: "nas.local", runningContainers: 4),
        .init(id: "3", name: "Pi (Hawser)", status: "down", type: "hawser",
              hostname: "pi.local", runningContainers: 0)
    ]

    static let systemInfo = SystemInfo(
        containersRunning: 9,
        containersStopped: 3,
        imagesCount: 24,
        cpuCount: 8,
        memTotalBytes: 16 * 1024 * 1024 * 1024,
        dockerVersion: "27.1.1",
        osName: "Debian GNU/Linux 12"
    )

    static let containers: [DockerContainer] = [
        c("a1b2c3", "ocis", "owncloud/ocis:latest", "running", "Up 3 days (healthy)", stack: "owncloud",
          ports: [.init(privatePort: 9200, publicPort: 9200, type: "tcp")], update: true),
        c("d4e5f6", "notesnook-sync", "streetwriters/notesnook-sync:latest", "running", "Up 6 hours", stack: "notesnook",
          ports: [.init(privatePort: 5264, publicPort: 5264, type: "tcp")]),
        c("99aa11", "mongodb", "mongo:7", "running", "Up 6 hours", stack: "notesnook"),
        c("77bb22", "minio", "minio/minio:latest", "running", "Up 6 hours", stack: "notesnook",
          ports: [.init(privatePort: 9000, publicPort: 9000, type: "tcp")], update: true),
        c("33cc44", "traefik", "traefik:v3.1", "running", "Up 12 days", stack: "edge",
          ports: [.init(privatePort: 443, publicPort: 443, type: "tcp"),
                  .init(privatePort: 80,  publicPort: 80,  type: "tcp")]),
        c("55dd66", "postgres", "postgres:16", "running", "Up 12 days", stack: "data"),
        c("11ee88", "grafana", "grafana/grafana:latest", "paused", "Paused", stack: "monitoring"),
        c("22ff99", "old-backup-job", "alpine:3.20", "exited", "Exited (0) 2 days ago"),
        c("44a0b1", "test-runner", "node:22-alpine", "exited", "Exited (1) 5 hours ago")
    ]

    static let images: [DockerImage] = [
        i("sha256:aaa", ["traefik:v3.1"], 168_000_000),
        i("sha256:bbb", ["postgres:16"], 438_000_000),
        i("sha256:ccc", ["owncloud/ocis:latest"], 612_000_000),
        i("sha256:ddd", ["mongo:7"], 821_000_000),
        i("sha256:eee", ["grafana/grafana:latest"], 402_000_000),
        i("sha256:fff", ["<none>:<none>"], 96_000_000)
    ]

    static let volumes: [DockerVolume] = [
        .init(name: "ocis_data", driver: "local", mountpoint: "/var/lib/docker/volumes/ocis_data/_data"),
        .init(name: "pg_data", driver: "local", mountpoint: "/var/lib/docker/volumes/pg_data/_data"),
        .init(name: "minio_data", driver: "local", mountpoint: "/var/lib/docker/volumes/minio_data/_data"),
        .init(name: "grafana_storage", driver: "local", mountpoint: "/var/lib/docker/volumes/grafana_storage/_data")
    ]

    static let networks: [DockerNetwork] = [
        .init(id: "net1", name: "edge", driver: "bridge", scope: "local"),
        .init(id: "net2", name: "notesnook_default", driver: "bridge", scope: "local"),
        .init(id: "net3", name: "owncloud_default", driver: "bridge", scope: "local"),
        .init(id: "net4", name: "host", driver: "host", scope: "local")
    ]

    static let stacks: [ComposeStack] = [
        .init(id: "owncloud", name: "owncloud", statusRaw: "running", serviceCount: 1),
        .init(id: "notesnook", name: "notesnook", statusRaw: "running", serviceCount: 3),
        .init(id: "edge", name: "edge", statusRaw: "running", serviceCount: 1),
        .init(id: "monitoring", name: "monitoring", statusRaw: "partial", serviceCount: 2),
        .init(id: "data", name: "data", statusRaw: "running", serviceCount: 1)
    ]

    static func randomStats() -> ContainerStats {
        ContainerStats(
            cpuPercent: Double.random(in: 0.4...38),
            memUsageBytes: Double.random(in: 60...900) * 1_000_000,
            memLimitBytes: 2 * 1024 * 1024 * 1024
        )
    }

    // helpers
    private static func c(_ id: String, _ name: String, _ image: String, _ state: String, _ status: String,
                          stack: String? = nil, ports: [PortMapping]? = nil, update: Bool = false) -> DockerContainer {
        DockerContainer(id: id, names: ["/\(name)"], image: image, stateRaw: state,
                        status: status, created: Date().addingTimeInterval(-86_400),
                        ports: ports, stackName: stack, updateAvailable: update)
    }

    private static func i(_ id: String, _ tags: [String], _ size: Double) -> DockerImage {
        DockerImage(id: id, repoTags: tags, sizeBytes: size, created: Date().addingTimeInterval(-86_400 * 7))
    }
}
