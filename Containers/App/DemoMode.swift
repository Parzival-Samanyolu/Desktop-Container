import AppKit
import ContainersKit
import Foundation

/// Sample data for screenshots and trying the app without the engine.
///
/// Launch with `-demo` to use it. Other launch arguments, read from `UserDefaults`:
/// - `-demoSection images` selects a sidebar item
/// - `-demoOpen web` opens a container's detail page
/// - `-demoTab logs` picks the detail tab
/// - `-demoMissingCLI YES` shows the install screen
/// - `-demoSnapshot /path/shot.png` saves the main window as a PNG after a few seconds, then quits
enum DemoMode {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    static var section: String? { UserDefaults.standard.string(forKey: "demoSection") }
    static var openContainer: String? { UserDefaults.standard.string(forKey: "demoOpen") }
    static var tab: String? { UserDefaults.standard.string(forKey: "demoTab") }
    static var cliMissing: Bool { UserDefaults.standard.bool(forKey: "demoMissingCLI") }

    /// Draws the main window into a PNG from inside the app, so screenshots need no
    /// screen recording permission (CI machines don't have it).
    @MainActor
    static func scheduleSnapshotIfRequested() {
        guard isEnabled, let path = UserDefaults.standard.string(forKey: "demoSnapshot") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            let url = URL(fileURLWithPath: path)
            let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 400 }
            if let window = windows.max(by: { $0.frame.width < $1.frame.width }),
               let view = window.contentView?.superview ?? window.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            } else {
                let report = NSApp.windows.map { "\($0.className) visible=\($0.isVisible) frame=\($0.frame)" }
                try? report.joined(separator: "\n").write(to: url.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            }
            NSApp.terminate(nil)
        }
    }
}

/// Answers `container` commands with canned output instead of running anything.
struct DemoRunner: CommandRunning {
    func run(_ executable: URL, arguments: [String], stdin: Data?) async throws -> CommandResult {
        try? await Task.sleep(for: .milliseconds(30))
        return CommandResult(exitCode: 0, stdout: Data(output(for: arguments).utf8), stderr: Data())
    }

    func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        let lines = arguments.first == "logs" ? DemoData.logLines(boot: arguments.contains("--boot")) : []
        return AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
    }

    private func output(for arguments: [String]) -> String {
        switch Array(arguments.prefix(2)) {
        case ["system", "status"]: return DemoData.status
        case ["system", "df"]: return DemoData.diskUsage
        case ["image", "list"]: return DemoData.json(DemoData.images)
        case ["volume", "list"]: return DemoData.json(DemoData.volumes)
        case ["network", "list"]: return DemoData.json(DemoData.networks)
        default: break
        }
        switch arguments.first {
        case "list": return DemoData.json(DemoData.containers)
        case "inspect":
            let ids = Set(arguments.dropFirst())
            return DemoData.json(DemoData.containers.filter { ids.contains(($0["id"] as? String) ?? "") })
        case "exec" where arguments.contains("-c"): return DemoData.listing
        default: return ""
        }
    }
}

enum DemoData {
    static func json(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func date(minutesAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-minutesAgo * 60))
    }

    private static func container(
        _ id: String, image: String, running: Bool, ip: String, minutesAgo: Double,
        cpus: Int = 4, memoryGB: Int = 1, ports: [(Int, Int)] = [], volumes: [(String, String)] = [],
        command: [String], env: [String] = [], labels: [String: String] = [:]
    ) -> [String: Any] {
        let mounts: [[String: Any]] = volumes.map { name, path in
            [
                "destination": path, "options": [String](),
                "source": "/Users/you/Library/Application Support/com.apple.container/volumes/\(name)/volume.img",
                "type": ["volume": ["name": name, "format": "ext4", "cache": ["auto": [:]], "sync": ["full": [:]]]],
            ]
        }
        var status: [String: Any] = [
            "state": running ? "running" : "stopped",
            "networks": running
                ? [["network": "default", "hostname": "\(id).", "ipv4Address": "\(ip)/24", "ipv4Gateway": "192.168.64.1"]]
                : [[String: Any]](),
        ]
        if running { status["startedDate"] = date(minutesAgo: minutesAgo) }
        return [
            "id": id,
            "configuration": [
                "id": id,
                "image": ["reference": image, "descriptor": ["digest": "sha256:" + String(repeating: id.first.map(String.init) ?? "a", count: 4) + "9f2c41d07b3e8a65", "mediaType": "application/vnd.oci.image.index.v1+json", "size": 10229]],
                "initProcess": ["executable": command[0], "arguments": Array(command.dropFirst()), "environment": ["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"] + env, "workingDirectory": "/"],
                "platform": ["os": "linux", "architecture": "arm64"],
                "resources": ["cpus": cpus, "memoryInBytes": memoryGB * 1_073_741_824],
                "publishedPorts": ports.map { ["hostAddress": "0.0.0.0", "hostPort": $0.0, "containerPort": $0.1, "proto": "tcp", "count": 1] },
                "mounts": mounts,
                "labels": labels,
                "creationDate": date(minutesAgo: minutesAgo + 60 * 24),
            ],
            "status": status,
        ]
    }

    static var containers: [[String: Any]] {
        [
            container("web", image: "docker.io/library/nginx:1.27", running: true, ip: "192.168.64.3", minutesAgo: 184,
                      ports: [(8080, 80)], volumes: [("site", "/usr/share/nginx/html")], command: ["nginx", "-g", "daemon off;"],
                      env: ["NGINX_VERSION=1.27.3"], labels: ["app": "storefront", "tier": "frontend"]),
            container("api", image: "ghcr.io/acme/storefront-api:2.4.1", running: true, ip: "192.168.64.4", minutesAgo: 182,
                      cpus: 2, memoryGB: 2, ports: [(3000, 3000)], volumes: [("uploads", "/srv/uploads")], command: ["node", "server.js"],
                      env: ["NODE_ENV=production", "DATABASE_URL=postgres://db:5432/shop"], labels: ["app": "storefront", "tier": "backend"]),
            container("db", image: "docker.io/library/postgres:17", running: true, ip: "192.168.64.5", minutesAgo: 190,
                      cpus: 2, memoryGB: 4, ports: [(5432, 5432)], volumes: [("pgdata", "/var/lib/postgresql/data")], command: ["docker-entrypoint.sh", "postgres"],
                      env: ["POSTGRES_DB=shop", "PGDATA=/var/lib/postgresql/data"], labels: ["app": "storefront", "tier": "data"]),
            container("cache", image: "docker.io/library/redis:7-alpine", running: true, ip: "192.168.64.6", minutesAgo: 47,
                      cpus: 1, memoryGB: 1, ports: [(6379, 6379)], command: ["redis-server", "--appendonly", "yes"]),
            container("worker", image: "docker.io/library/python:3.13-slim", running: false, ip: "", minutesAgo: 0,
                      cpus: 2, memoryGB: 1, command: ["python", "-m", "jobs.worker"]),
            container("docs-preview", image: "docker.io/library/node:22-alpine", running: false, ip: "", minutesAgo: 0,
                      command: ["npm", "run", "preview"]),
        ]
    }

    private static func image(_ name: String, minutesAgo: Double, arm: Int, amd: Int) -> [String: Any] {
        let hash = name.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
        let hex = String(hash % 0xFFFF_FFFF_FFFF, radix: 16)
        let digest = "sha256:" + String(repeating: "0", count: max(0, 12 - hex.count)) + hex + "4b1f0e9c2d7a6538e1f4"
        return [
            "id": String(digest.dropFirst(7)),
            "configuration": ["name": name, "creationDate": date(minutesAgo: minutesAgo),
                              "descriptor": ["digest": digest, "mediaType": "application/vnd.oci.image.index.v1+json", "size": 10229]],
            "variants": [
                ["platform": ["os": "linux", "architecture": "arm64", "variant": "v8"], "digest": digest, "size": arm, "config": [:]],
                ["platform": ["os": "linux", "architecture": "amd64"], "digest": digest, "size": amd, "config": [:]],
            ],
        ]
    }

    static var images: [[String: Any]] {
        [
            image("docker.io/library/nginx:1.27", minutesAgo: 60 * 24 * 9, arm: 68_400_000, amd: 71_200_000),
            image("ghcr.io/acme/storefront-api:2.4.1", minutesAgo: 60 * 5, arm: 182_000_000, amd: 186_500_000),
            image("docker.io/library/postgres:17", minutesAgo: 60 * 24 * 14, arm: 151_300_000, amd: 155_800_000),
            image("docker.io/library/redis:7-alpine", minutesAgo: 60 * 24 * 21, arm: 16_900_000, amd: 17_400_000),
            image("docker.io/library/python:3.13-slim", minutesAgo: 60 * 24 * 3, arm: 49_800_000, amd: 51_000_000),
            image("docker.io/library/node:22-alpine", minutesAgo: 60 * 24 * 6, arm: 57_100_000, amd: 59_300_000),
            image("docker.io/library/alpine:latest", minutesAgo: 60 * 24 * 30, arm: 3_990_000, amd: 3_620_000),
            image("docker.io/library/golang:1.24", minutesAgo: 60 * 24 * 40, arm: 312_000_000, amd: 318_000_000),
        ]
    }

    private static func volume(_ name: String, minutesAgo: Double, size: Int? = nil, anonymous: Bool = false) -> [String: Any] {
        var config: [String: Any] = [
            "name": name, "driver": "local", "format": "ext4",
            "source": "/Users/you/Library/Application Support/com.apple.container/volumes/\(name)/volume.img",
            "creationDate": date(minutesAgo: minutesAgo), "options": [:],
            "labels": anonymous ? ["com.apple.container.resource.anonymous": ""] : [:],
        ]
        if let size { config["sizeInBytes"] = size }
        return ["id": name, "configuration": config]
    }

    static var volumes: [[String: Any]] {
        [
            volume("site", minutesAgo: 60 * 24 * 9, size: 10_737_418_240),
            volume("pgdata", minutesAgo: 60 * 24 * 14, size: 53_687_091_200),
            volume("uploads", minutesAgo: 60 * 24 * 2),
            volume("go-build-cache", minutesAgo: 60 * 24 * 40),
        ]
    }

    static var networks: [[String: Any]] {
        [
            ["id": "default",
             "configuration": ["name": "default", "mode": "nat", "plugin": "container-network-vmnet", "options": [:],
                               "labels": ["com.apple.container.resource.role": "builtin"], "creationDate": date(minutesAgo: 60 * 24 * 40)],
             "status": ["ipv4Subnet": "192.168.64.0/24", "ipv4Gateway": "192.168.64.1"]],
            ["id": "backend",
             "configuration": ["name": "backend", "mode": "hostOnly", "plugin": "container-network-vmnet", "options": [:],
                               "labels": [:], "creationDate": date(minutesAgo: 60 * 24 * 7)],
             "status": ["ipv4Subnet": "10.20.0.0/24", "ipv4Gateway": "10.20.0.1"]],
        ]
    }

    static let status = json([
        "status": "running",
        "client": ["version": "0.12.0", "build": "release", "commit": "ebd605d", "appName": "container"],
        "server": ["version": "0.12.0", "build": "release", "commit": "ebd605d", "appName": "container-apiserver"],
        "host": ["architecture": "arm64", "operatingSystem": "Version 27.0 (Build 27A100)", "cpus": 12],
        "paths": ["appRoot": "/Users/you/Library/Application Support/com.apple.container/", "installRoot": "/usr/local/"],
        "resources": ["containersTotal": 6, "containersRunning": 4, "images": 8],
    ] as [String: Any])

    static let diskUsage = json([
        "images": ["total": 8, "active": 4, "sizeInBytes": 841_390_000, "reclaimable": 422_790_000],
        "containers": ["total": 6, "active": 4, "sizeInBytes": 96_400_000, "reclaimable": 12_800_000],
        "volumes": ["total": 4, "active": 3, "sizeInBytes": 2_310_000_000, "reclaimable": 1_180_000_000],
    ] as [String: Any])

    static let listing = """
    4096|1765900000|drwxr-xr-x|directory|1|assets
    4096|1765903600|drwxr-xr-x|directory|1|css
    4096|1765907200|drwxr-xr-x|directory|1|images
    4096|1765800000|drwxr-xr-x|directory|1|.well-known
    18342|1765990000|-rw-r--r--|regular file|0|index.html
    9120|1765980000|-rw-r--r--|regular file|0|about.html
    7311|1765970000|-rw-r--r--|regular file|0|checkout.html
    15086|1765700000|-rw-r--r--|regular file|0|favicon.ico
    64|1765600000|-rw-r--r--|regular file|0|robots.txt
    2210|1765950000|-rw-r--r--|regular file|0|sitemap.xml
    """

    static func logLines(boot: Bool) -> [String] {
        if boot {
            return [
                "[    0.000000] Booting Linux on physical CPU 0x0000000000 [0x610f0000]",
                "[    0.000000] Linux version 6.12.28 (container@apple) #1 SMP PREEMPT",
                "[    0.031044] Memory: 1001896K/1048576K available",
                "[    0.212530] virtio_net virtio1 eth0: renamed from eth0",
                "[    0.390221] EXT4-fs (vdb): mounted filesystem with ordered data mode",
                "[    0.402113] vminitd: starting container process",
            ]
        }
        let paths = ["/", "/css/site.css", "/assets/app.js", "/images/hero.jpg", "/checkout.html", "/api/cart", "/favicon.ico", "/about.html"]
        let agents = ["Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Safari/605.1.15", "curl/8.7.1"]
        var lines = [
            "/docker-entrypoint.sh: Configuration complete; ready for start up",
            "2026/12/17 08:00:01 [notice] 1#1: nginx/1.27.3",
            "2026/12/17 08:00:01 [notice] 1#1: start worker processes",
        ]
        for index in 0..<46 {
            let path = paths[index % paths.count]
            let code = path == "/api/cart" ? 502 : (index % 11 == 0 ? 304 : 200)
            let minute = String(format: "%02d", 3 + index / 4)
            let second = String(format: "%02d", (index * 13) % 60)
            lines.append("192.168.64.1 - - [17/Dec/2026:08:\(minute):\(second) +0000] \"GET \(path) HTTP/1.1\" \(code) \(1200 + index * 37) \"-\" \"\(agents[index % 2])\"")
        }
        return lines
    }
}
