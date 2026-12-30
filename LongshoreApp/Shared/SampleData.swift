import Foundation

/// Bundled data used by demo mode and SwiftUI previews so the whole app is
/// explorable without configuring a real server — including multi-host Hawser switching.
enum SampleData {
    static let server = Server(name: "homeserv", urlString: "https://demo.local", authMethod: .apiToken)

    static let environments: [DockerEnvironment] = [
        .init(id: "1", name: "Local", status: "up", type: "local",
              hostname: "homeserv", runningContainers: 9, totalContainers: 12),
        .init(id: "2", name: "NAS", status: "up", type: "hawser",
              hostname: "nas.local", runningContainers: 4, totalContainers: 5),
        .init(id: "3", name: "Pi", status: "down", type: "hawser",
              hostname: "pi.local", runningContainers: 0, totalContainers: 2)
    ]

    static func systemInfo(for envID: String) -> SystemInfo {
        switch envID {
        case "2":
            return SystemInfo(
                containersRunning: 4,
                containersStopped: 1,
                imagesCount: 11,
                cpuCount: 4,
                memTotalBytes: 32 * 1024 * 1024 * 1024,
                dockerVersion: "27.1.1",
                osName: "TrueNAS SCALE 24.10"
            )
        case "3":
            return SystemInfo(
                containersRunning: 0,
                containersStopped: 2,
                imagesCount: 5,
                cpuCount: 4,
                memTotalBytes: 4 * 1024 * 1024 * 1024,
                dockerVersion: "26.1.4",
                osName: "Raspberry Pi OS 12"
            )
        default:
            return SystemInfo(
                containersRunning: 9,
                containersStopped: 3,
                imagesCount: 24,
                cpuCount: 8,
                memTotalBytes: 16 * 1024 * 1024 * 1024,
                dockerVersion: "27.1.1",
                osName: "Debian GNU/Linux 12"
            )
        }
    }

    static func hostUsage(for envID: String) -> HostUsage {
        switch envID {
        case "2":
            return HostUsage(
                cpuPercent: 11.0,
                memPercent: 29.4,
                memUsedBytes: 9.4 * 1_073_741_824,
                memTotalBytes: 32 * 1_073_741_824,
                perContainerCPU: ["nas-jellyfin": 4.6, "nas-immich": 3.5, "nas-smb": 0.5, "nas-syncthing": 2.4]
            )
        case "3":
            return HostUsage(cpuPercent: 0, memPercent: 0, memUsedBytes: 0, memTotalBytes: 4 * 1_073_741_824, perContainerCPU: [:])
        default:
            return HostUsage(
                cpuPercent: 18.0,
                memPercent: 39.0,
                memUsedBytes: 6.24 * 1_073_741_824,
                memTotalBytes: 16 * 1_073_741_824,
                perContainerCPU: [
                    "a1b2c3": 4.2,
                    "d4e5f6": 1.8,
                    "99aa11": 3.5,
                    "77bb22": 2.4,
                    "33cc44": 1.9,
                    "55dd66": 3.1,
                    "66ee77": 0.6,
                    "77ff88": 1.2,
                    "88aa99": 0.4
                ]
            )
        }
    }

    static func allDashboardStats() -> [DashboardEnvironmentStats] {
        [dashboardStats(for: "1"), dashboardStats(for: "2"), dashboardStats(for: "3")]
    }

    static func dashboardStats(for envID: String) -> DashboardEnvironmentStats {
        switch envID {
        case "2":
            let cpu = max(1.0, 11.0 + Double.random(in: -2.2...2.8))
            let memTotal = 32.0 * 1_073_741_824.0
            let memPct = max(5.0, 29.4 + Double.random(in: -1.1...1.4))
            return DashboardEnvironmentStats(
                id: "2",
                name: "NAS",
                host: "nas.local",
                connectionType: "hawser",
                online: true,
                containers: .init(total: 5, running: 4, stopped: 1, paused: 0, restarting: 0, unhealthy: 0, pendingUpdates: 1),
                images: .init(total: 11, totalSize: 6.8 * 1_073_741_824.0),
                volumes: .init(total: 6, totalSize: 14.2 * 1_073_741_824.0),
                networks: .init(total: 3),
                stacks: .init(total: 4, running: 3, stopped: 0, partial: 1),
                containersSize: 420_000_000,
                buildCacheSize: 185_000_000,
                metrics: .init(cpuPercent: cpu, memoryPercent: memPct, memoryTotal: memTotal, memoryUsed: memTotal * (memPct / 100.0))
            )
        case "3":
            return DashboardEnvironmentStats(
                id: "3",
                name: "Pi",
                host: "pi.local",
                connectionType: "hawser",
                online: false,
                containers: .init(total: 2, running: 0, stopped: 2, paused: 0, restarting: 0, unhealthy: 0, pendingUpdates: 0),
                images: .init(total: 5, totalSize: 1.4 * 1_073_741_824.0),
                volumes: .init(total: 2, totalSize: 310_000_000),
                networks: .init(total: 2),
                stacks: .init(total: 1, running: 0, stopped: 1, partial: 0),
                containersSize: 0,
                buildCacheSize: 0,
                metrics: .init(cpuPercent: 0, memoryPercent: 0, memoryTotal: 4.0 * 1_073_741_824.0, memoryUsed: 0)
            )
        default:
            let cpu = max(1.0, 18.0 + Double.random(in: -3.5...4.2))
            let memTotal = 16.0 * 1_073_741_824.0
            let memPct = max(8.0, 39.0 + Double.random(in: -1.4...1.8))
            return DashboardEnvironmentStats(
                id: "1",
                name: "Local",
                host: "homeserv.local",
                connectionType: "local",
                online: true,
                containers: .init(total: 12, running: 9, stopped: 3, paused: 0, restarting: 0, unhealthy: 0, pendingUpdates: 2),
                images: .init(total: 24, totalSize: 9.6 * 1_073_741_824.0),
                volumes: .init(total: 5, totalSize: 4.8 * 1_073_741_824.0),
                networks: .init(total: 4),
                stacks: .init(total: 6, running: 5, stopped: 0, partial: 1),
                containersSize: 780_000_000,
                buildCacheSize: 1.2 * 1_073_741_824.0,
                metrics: .init(cpuPercent: cpu, memoryPercent: memPct, memoryTotal: memTotal, memoryUsed: memTotal * (memPct / 100.0))
            )
        }
    }

    static func containerStatsAll(for envID: String) -> [ContainerStats] {
        let tick = max(1.0, Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86_400))
        if envID == "3" { return [] }
        if envID == "2" {
            let limit = 32.0 * 1_073_741_824.0
            return [
                ContainerStats(containerID: "nas-jellyfin", name: "jellyfin", stack: "media",
                               cpuPercent: max(0.5, 4.6 + Double.random(in: -1.0...1.6)),
                               memUsageBytes: 3.1 * 1_073_741_824.0, memLimitBytes: limit, memoryPercentRaw: 9.7,
                               networkRxBytes: tick * 92_000, networkTxBytes: tick * 480_000,
                               blockReadBytes: tick * 210_000, blockWriteBytes: tick * 18_000),
                ContainerStats(containerID: "nas-immich", name: "immich", stack: "photos",
                               cpuPercent: max(0.4, 3.5 + Double.random(in: -0.8...1.2)),
                               memUsageBytes: 4.2 * 1_073_741_824.0, memLimitBytes: limit, memoryPercentRaw: 13.1,
                               networkRxBytes: tick * 64_000, networkTxBytes: tick * 125_000,
                               blockReadBytes: tick * 145_000, blockWriteBytes: tick * 84_000),
                ContainerStats(containerID: "nas-syncthing", name: "syncthing", stack: "sync",
                               cpuPercent: max(0.2, 2.4 + Double.random(in: -0.5...0.7)),
                               memUsageBytes: 620_000_000, memLimitBytes: limit, memoryPercentRaw: 1.8,
                               networkRxBytes: tick * 41_000, networkTxBytes: tick * 39_000,
                               blockReadBytes: tick * 22_000, blockWriteBytes: tick * 31_000),
                ContainerStats(containerID: "nas-smb", name: "samba", stack: "backup",
                               cpuPercent: max(0.1, 0.5 + Double.random(in: -0.2...0.3)),
                               memUsageBytes: 190_000_000, memLimitBytes: limit, memoryPercentRaw: 0.6,
                               networkRxBytes: tick * 15_000, networkTxBytes: tick * 28_000,
                               blockReadBytes: tick * 12_000, blockWriteBytes: tick * 9_000)
            ]
        }
        let hostLimit = 16.0 * 1_073_741_824.0
        return [
            ContainerStats(containerID: "a1b2c3", name: "ocis", stack: "owncloud",
                           cpuPercent: max(0.5, 4.2 + Double.random(in: -1.1...1.5)),
                           memUsageBytes: 1.9 * 1_073_741_824.0, memLimitBytes: 2.0 * 1_073_741_824.0, memoryPercentRaw: 95.0,
                           networkRxBytes: tick * 48_000, networkTxBytes: tick * 74_000,
                           blockReadBytes: tick * 36_000, blockWriteBytes: tick * 19_000),
            ContainerStats(containerID: "99aa11", name: "notesnook-sync", stack: "notesnook",
                           cpuPercent: max(0.4, 3.5 + Double.random(in: -0.9...1.2)),
                           memUsageBytes: 640_000_000, memLimitBytes: hostLimit, memoryPercentRaw: 3.7,
                           networkRxBytes: tick * 31_000, networkTxBytes: tick * 44_000,
                           blockReadBytes: tick * 14_000, blockWriteBytes: tick * 27_000),
            ContainerStats(containerID: "55dd66", name: "postgres", stack: "data",
                           cpuPercent: max(0.3, 3.1 + Double.random(in: -0.7...1.0)),
                           memUsageBytes: 1.4 * 1_073_741_824.0, memLimitBytes: hostLimit, memoryPercentRaw: 8.8,
                           networkRxBytes: tick * 29_000, networkTxBytes: tick * 26_000,
                           blockReadBytes: tick * 62_000, blockWriteBytes: tick * 54_000),
            ContainerStats(containerID: "77bb22", name: "minio", stack: "notesnook",
                           cpuPercent: max(0.2, 2.4 + Double.random(in: -0.6...0.8)),
                           memUsageBytes: 890_000_000, memLimitBytes: hostLimit, memoryPercentRaw: 5.2,
                           networkRxBytes: tick * 52_000, networkTxBytes: tick * 61_000,
                           blockReadBytes: tick * 44_000, blockWriteBytes: tick * 38_000),
            ContainerStats(containerID: "33cc44", name: "traefik", stack: "edge",
                           cpuPercent: max(0.2, 1.9 + Double.random(in: -0.4...0.7)),
                           memUsageBytes: 210_000_000, memLimitBytes: hostLimit, memoryPercentRaw: 1.2,
                           networkRxBytes: tick * 88_000, networkTxBytes: tick * 91_000,
                           blockReadBytes: tick * 2_000, blockWriteBytes: tick * 4_500),
            ContainerStats(containerID: "d4e5f6", name: "mongodb", stack: "notesnook",
                           cpuPercent: max(0.1, 1.8 + Double.random(in: -0.4...0.6)),
                           memUsageBytes: 1.1 * 1_073_741_824.0, memLimitBytes: hostLimit, memoryPercentRaw: 6.9,
                           networkRxBytes: tick * 19_000, networkTxBytes: tick * 22_000,
                           blockReadBytes: tick * 28_000, blockWriteBytes: tick * 33_000)
        ]
    }

    static let containers: [DockerContainer] = [
        c("a1b2c3", "ocis", "owncloud/ocis:latest", "running", "Up 3 days (healthy)", stack: "owncloud",
          ports: [.init(privatePort: 9200, publicPort: 9200, type: "tcp")], update: true),
        c("77bb22", "minio", "minio/minio:latest", "running", "Up 6 hours (healthy)", stack: "notesnook",
          ports: [.init(privatePort: 9000, publicPort: 9000, type: "tcp"),
                  .init(privatePort: 9001, publicPort: 9001, type: "tcp")], update: true),
        c("33cc44", "traefik", "traefik:v3.1", "running", "Up 12 days (healthy)", stack: "edge",
          ports: [.init(privatePort: 443, publicPort: 443, type: "tcp"),
                  .init(privatePort: 80,  publicPort: 80,  type: "tcp")]),
        c("d4e5f6", "notesnook-sync", "streetwriters/notesnook-sync:latest", "running", "Up 6 hours", stack: "notesnook",
          ports: [.init(privatePort: 5264, publicPort: 5264, type: "tcp")]),
        c("99aa11", "mongodb", "mongo:7", "running", "Up 6 hours", stack: "notesnook"),
        c("55dd66", "postgres", "postgres:16", "running", "Up 12 days (healthy)", stack: "data",
          ports: [.init(privatePort: 5432, publicPort: 5432, type: "tcp")]),
        c("66ee77", "redis", "redis:7-alpine", "running", "Up 12 days", stack: "data"),
        c("77ff88", "prometheus", "prom/prometheus:v2.54", "running", "Up 8 days", stack: "monitoring",
          ports: [.init(privatePort: 9090, publicPort: 9090, type: "tcp")]),
        c("88aa99", "dockhand", "fnsys/dockhand:latest", "running", "Up 14 days (healthy)", stack: "infra",
          ports: [.init(privatePort: 3000, publicPort: 3000, type: "tcp")]),
        c("11ee88", "grafana", "grafana/grafana:latest", "paused", "Paused", stack: "monitoring",
          ports: [.init(privatePort: 3000, publicPort: 3001, type: "tcp")]),
        c("22ff99", "old-backup-job", "alpine:3.20", "exited", "Exited (0) 2 days ago"),
        c("44a0b1", "test-runner", "node:22-alpine", "exited", "Exited (1) 5 hours ago")
    ]

    static func containers(for envID: String) -> [DockerContainer] {
        switch envID {
        case "2":
            return [
                c("nas-jellyfin", "jellyfin", "jellyfin/jellyfin:latest", "running", "Up 19 days (healthy)", stack: "media",
                  ports: [.init(privatePort: 8096, publicPort: 8096, type: "tcp")], update: true),
                c("nas-immich", "immich-server", "ghcr.io/immich-app/immich-server:release", "running", "Up 9 days (healthy)", stack: "photos",
                  ports: [.init(privatePort: 2283, publicPort: 2283, type: "tcp")]),
                c("nas-syncthing", "syncthing", "lscr.io/linuxserver/syncthing:latest", "running", "Up 19 days", stack: "sync",
                  ports: [.init(privatePort: 8384, publicPort: 8384, type: "tcp")]),
                c("nas-smb", "samba-timemachine", "mbentley/timemachine:smb", "running", "Up 19 days", stack: "backup"),
                c("nas-handbrake", "handbrake", "jlesage/handbrake:latest", "exited", "Exited (0) 4 days ago", stack: "media")
            ]
        case "3":
            return [
                c("pi-pihole", "pihole", "pihole/pihole:latest", "exited", "Exited (0) 1 day ago", stack: "dns"),
                c("pi-unbound", "unbound", "mvance/unbound-rpi:latest", "exited", "Exited (0) 1 day ago", stack: "dns")
            ]
        default:
            return containers
        }
    }

    static let images: [DockerImage] = [
        i("sha256:aaa1122334455", ["traefik:v3.1"], 168_000_000),
        i("sha256:bbb2233445566", ["postgres:16"], 438_000_000),
        i("sha256:ccc3344556677", ["owncloud/ocis:latest"], 612_000_000),
        i("sha256:ddd4455667788", ["mongo:7"], 821_000_000),
        i("sha256:eee5566778899", ["grafana/grafana:latest"], 402_000_000),
        i("sha256:1116677889900", ["minio/minio:latest"], 214_000_000),
        i("sha256:2227788990011", ["redis:7-alpine"], 41_000_000),
        i("sha256:fff9900112233", ["<none>:<none>"], 96_000_000)
    ]

    static let volumes: [DockerVolume] = [
        .init(name: "ocis_data", driver: "local", mountpoint: "/var/lib/docker/volumes/ocis_data/_data"),
        .init(name: "pg_data", driver: "local", mountpoint: "/var/lib/docker/volumes/pg_data/_data"),
        .init(name: "minio_data", driver: "local", mountpoint: "/var/lib/docker/volumes/minio_data/_data"),
        .init(name: "grafana_storage", driver: "local", mountpoint: "/var/lib/docker/volumes/grafana_storage/_data"),
        .init(name: "old_tmp_cache", driver: "local", mountpoint: "/var/lib/docker/volumes/old_tmp_cache/_data")
    ]

    static let networks: [DockerNetwork] = [
        .init(id: "net1", name: "edge", driver: "bridge", scope: "local", subnet: "172.20.0.0/16"),
        .init(id: "net2", name: "notesnook_default", driver: "bridge", scope: "local", subnet: "172.21.0.0/16"),
        .init(id: "net3", name: "owncloud_default", driver: "bridge", scope: "local", subnet: "172.22.0.0/16"),
        .init(id: "net4", name: "host", driver: "host", scope: "local", subnet: nil)
    ]

    static let stacks: [ComposeStack] = [
        .init(id: "owncloud", name: "owncloud", statusRaw: "running", serviceCount: 1),
        .init(id: "notesnook", name: "notesnook", statusRaw: "running", serviceCount: 3),
        .init(id: "edge", name: "edge", statusRaw: "running", serviceCount: 1),
        .init(id: "monitoring", name: "monitoring", statusRaw: "partial", serviceCount: 2),
        .init(id: "data", name: "data", statusRaw: "running", serviceCount: 2),
        .init(id: "infra", name: "infra", statusRaw: "running", serviceCount: 1)
    ]

    static func stacks(for envID: String) -> [ComposeStack] {
        switch envID {
        case "2":
            return [
                .init(id: "media", name: "media", statusRaw: "partial", serviceCount: 2),
                .init(id: "photos", name: "photos", statusRaw: "running", serviceCount: 1),
                .init(id: "sync", name: "sync", statusRaw: "running", serviceCount: 1),
                .init(id: "backup", name: "backup", statusRaw: "running", serviceCount: 1)
            ]
        case "3":
            return [.init(id: "dns", name: "dns", statusRaw: "exited", serviceCount: 2)]
        default:
            return stacks
        }
    }

    static func composeYAML(for stackName: String) -> String {
        switch stackName {
        case "owncloud":
            return """
            services:
              ocis:
                image: owncloud/ocis:latest
                container_name: ocis
                restart: unless-stopped
                ports:
                  - "9200:9200"
                environment:
                  OCIS_URL: https://cloud.homelab.lan
                  OCIS_INSECURE: "false"
                  PROXY_TLS: "false"
                volumes:
                  - ocis_data:/var/lib/ocis
                networks:
                  - edge
            volumes:
              ocis_data:
            networks:
              edge:
                external: true
            """
        case "notesnook":
            return """
            services:
              notesnook-sync:
                image: streetwriters/notesnook-sync:latest
                restart: unless-stopped
                ports:
                  - "5264:5264"
                depends_on:
                  - mongodb
                  - minio
              mongodb:
                image: mongo:7
                restart: unless-stopped
              minio:
                image: minio/minio:latest
                command: server /data --console-address ":9001"
                ports:
                  - "9000:9000"
                  - "9001:9001"
                volumes:
                  - minio_data:/data
            volumes:
              minio_data:
            """
        default:
            return """
            services:
              \(stackName):
                image: \(stackName):latest
                restart: unless-stopped
            """
        }
    }

    static func inspect(for id: String) -> ContainerInspect {
        ContainerInspect(
            restartPolicy: "unless-stopped",
            command: "/usr/bin/ocis server",
            workingDir: "/var/lib/ocis",
            hostname: "ocis-01",
            startedAt: "2026-12-18T09:14:22Z",
            healthStatus: "healthy",
            env: [
                .init(key: "OCIS_URL", value: "https://cloud.homelab.lan"),
                .init(key: "TZ", value: "America/New_York"),
                .init(key: "OCIS_LOG_LEVEL", value: "info"),
                .init(key: "IDM_ADMIN_PASSWORD", value: "s3cr3t-homelab-pass"),
                .init(key: "PROXY_OIDC_CLIENT_SECRET", value: "dh_live_99a8c1f2e0")
            ],
            mounts: [
                .init(type: "volume", source: "ocis_data", destination: "/var/lib/ocis", readOnly: false),
                .init(type: "bind", source: "/etc/localtime", destination: "/etc/localtime", readOnly: true)
            ],
            networks: [
                .init(name: "edge", ipAddress: "172.20.0.14", gateway: "172.20.0.1"),
                .init(name: "owncloud_default", ipAddress: "172.22.0.2", gateway: "172.22.0.1")
            ],
            labels: [
                "com.docker.compose.project": "owncloud",
                "traefik.enable": "true"
            ]
        )
    }

    static func randomStats(for id: String = "") -> ContainerStats {
        let tick = max(1.0, Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86_400))
        let baseCPU = id == "a1b2c3" ? Double.random(in: 2.8...7.4) : Double.random(in: 0.5...24.0)
        let usage = Double.random(in: 280...348) * 1_000_000
        let limit = 2.0 * 1_024 * 1_024 * 1_024
        return ContainerStats(
            containerID: id,
            cpuPercent: baseCPU,
            memUsageBytes: usage,
            memoryRawBytes: usage + 24_000_000,
            memoryCacheBytes: 24_000_000,
            memLimitBytes: limit,
            memoryPercentRaw: (usage / limit) * 100.0,
            networkRxBytes: tick * 42_000,
            networkTxBytes: tick * 61_000,
            blockReadBytes: tick * 28_000,
            blockWriteBytes: tick * 14_000
        )
    }

    // helpers
    private static func c(_ id: String, _ name: String, _ image: String, _ state: String, _ status: String,
                          stack: String? = nil, ports: [PortMapping]? = nil, update: Bool = false) -> DockerContainer {
        DockerContainer(id: id, names: ["/\(name)"], image: image, stateRaw: state,
                        status: status, created: Date().addingTimeInterval(-86_400 * 3),
                        ports: ports, stackName: stack, updateAvailable: update)
    }

    private static func i(_ id: String, _ tags: [String], _ size: Double) -> DockerImage {
        DockerImage(id: id, repoTags: tags, sizeBytes: size, created: Date().addingTimeInterval(-86_400 * 7))
    }
}
