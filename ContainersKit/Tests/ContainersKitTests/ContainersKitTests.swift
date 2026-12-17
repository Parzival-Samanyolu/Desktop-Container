import Foundation
import Testing
@testable import ContainersKit

// MARK: Helpers

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    try ContainerCLI.decode(type, from: fixture(name), arguments: [])
}

/// Returns canned results and records every invocation.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    var responses: [String: CommandResult] = [:]
    private(set) var calls: [[String]] = []
    private let lock = NSLock()

    func respond(_ arguments: [String], exitCode: Int32 = 0, stdout: Data = Data(), stderr: String = "") {
        responses[arguments.joined(separator: " ")] = CommandResult(
            exitCode: exitCode, stdout: stdout, stderr: Data(stderr.utf8))
    }

    func run(_ executable: URL, arguments: [String], stdin: Data?) async throws -> CommandResult {
        lock.withLock { calls.append(arguments) }
        return responses[arguments.joined(separator: " ")] ?? CommandResult(exitCode: 0, stdout: Data(), stderr: Data())
    }

    func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        lock.withLock { calls.append(arguments) }
        return AsyncThrowingStream { $0.finish() }
    }
}

func makeEngine(_ runner: FakeRunner) -> ContainerEngine {
    ContainerEngine(cli: ContainerCLI(executableURL: URL(fileURLWithPath: "/usr/local/bin/container"), runner: runner))
}

// MARK: Models

@Suite struct ContainerDecodingTests {
    @Test func decodesRunningContainer() throws {
        let containers = try decode([ContainerSummary].self, "container-list.json")
        #expect(containers.count == 3)
        let web = containers[0]
        #expect(web.id == "web")
        #expect(web.state == .running)
        #expect(web.imageReference == "docker.io/library/nginx:latest")
        #expect(web.image.displayName == "nginx:latest")
        #expect(web.architecture == "arm64")
        #expect(web.cpus == 4)
        #expect(web.memoryBytes == 1_073_741_824)
        #expect(web.ipAddresses == ["192.168.64.3"])
        #expect(web.ports == [PortMapping(hostPort: 8080, containerPort: 80)])
        #expect(web.ports.first?.displayString == "8080→80/tcp")
        #expect(web.ports.first?.browserURL == URL(string: "http://localhost:8080"))
        #expect(web.command == ["nginx", "-g", "daemon off;"])
        #expect(web.labels == ["app": "web"])
        #expect(web.startedDate == JSON.parseISO8601("2026-12-17T08:00:00Z"))
        #expect(web.mounts.count == 2)
        #expect(web.mounts[0] == MountInfo(kind: .volume, source: "site", destination: "/usr/share/nginx/html", readOnly: false))
        #expect(web.mounts[1] == MountInfo(kind: .bind, source: "/Users/me/config", destination: "/config", readOnly: true))
        #expect(web.volumeNames == ["site"])
    }

    @Test func decodesLegacyAndMinimalFields() throws {
        let containers = try decode([ContainerSummary].self, "container-list.json")
        let db = containers[1]
        #expect(db.state == .stopped)
        #expect(db.ipAddresses == ["192.168.64.4"])
        #expect(db.startedDate == nil)
        #expect(db.ports.isEmpty)

        let odd = containers[2]
        #expect(odd.state == .unknown)
        #expect(odd.startedDate == nil)
        #expect(odd.image.displayName == "ghcr.io/acme/tool@abcdef012345")
    }

    @Test func statesSortRunningFirst() {
        #expect([ContainerState.stopped, .running, .unknown].sorted() == [.running, .stopped, .unknown])
    }

    @Test func decodesImages() throws {
        let images = try decode([ImageSummary].self, "image-list.json")
        #expect(images.count == 2)
        let nginx = images[0]
        #expect(nginx.parsedReference.displayName == "nginx:latest")
        #expect(nginx.shortID == "0a399eb16751")
        #expect(nginx.platforms == ["linux/arm64/v8", "linux/amd64"])
        #expect(nginx.size == 72_000_000)
        let app = images[1]
        #expect(app.parsedReference.registry == "localhost:5000")
        #expect(app.parsedReference.displayName == "localhost:5000/team/app:1.2")
        #expect(app.size == 12_000)
        #expect(app.creationDate != nil)
    }

    @Test func decodesVolumes() throws {
        let volumes = try decode([VolumeSummary].self, "volume-list.json")
        #expect(volumes.map(\.name) == ["site", "3f2a"])
        #expect(volumes[0].sizeInBytes == 549_755_813_888)
        #expect(!volumes[0].isAnonymous)
        #expect(volumes[1].isAnonymous)
        #expect(volumes[1].creationDate != nil)
    }

    @Test func decodesNetworks() throws {
        let networks = try decode([NetworkSummary].self, "network-list.json")
        #expect(networks.map(\.name) == ["default", "backend"])
        #expect(networks[0].isBuiltin)
        #expect(networks[0].ipv4Subnet == "192.168.64.0/24")
        #expect(networks[0].ipv4Gateway == "192.168.64.1")
        #expect(!networks[1].isBuiltin)
        #expect(networks[1].mode == "hostOnly")
        #expect(networks[1].ipv4Gateway == "10.10.0.1")
    }

    @Test func decodesSystemOutput() throws {
        let info = try decode(SystemInfo.self, "status-running.json")
        #expect(info.client?.version == "0.12.0")
        #expect(info.resources?.containersRunning == 1)
        let df = try decode(DiskUsage.self, "df.json")
        #expect(df.totalBytes == 164_005_000)
        #expect(df.reclaimableBytes == 72_001_000)
        let versions = try decode([VersionInfo].self, "version.json")
        #expect(versions.map(\.appName) == ["container", "container-apiserver"])
        let stats = try decode([ContainerStats].self, "stats.json")
        #expect(stats.first?.cpuUtilization == 12.5)
    }

    @Test func emptyOutputIsAnEmptyList() throws {
        let containers = try ContainerCLI.decode([ContainerSummary].self, from: Data("\n".utf8), arguments: [])
        #expect(containers.isEmpty)
    }
}

@Suite struct ImageReferenceTests {
    @Test(arguments: [
        ("alpine", "docker.io", "library/alpine", "latest", "alpine:latest"),
        ("docker.io/library/nginx:1.27", "docker.io", "library/nginx", "1.27", "nginx:1.27"),
        ("bitnami/redis:7", "docker.io", "bitnami/redis", "7", "bitnami/redis:7"),
        ("ghcr.io/org/app:main", "ghcr.io", "org/app", "main", "ghcr.io/org/app:main"),
        ("localhost:5000/app", "localhost:5000", "app", "latest", "localhost:5000/app:latest"),
    ])
    func parses(raw: String, registry: String, repository: String, tag: String, display: String) {
        let reference = ImageReference(raw)
        #expect(reference.registry == registry)
        #expect(reference.repository == repository)
        #expect(reference.tag == tag)
        #expect(reference.displayName == display)
    }
}

// MARK: Engine

@Suite struct EngineTests {
    @Test func statusRunning() async throws {
        let runner = FakeRunner()
        runner.respond(["system", "status", "--format", "json"], stdout: try fixture("status-running.json"))
        let status = try await makeEngine(runner).status()
        #expect(status.isRunning)
        #expect(status.info?.server?.version == "0.12.0")
    }

    @Test func statusStoppedExitsNonzeroButStillParses() async throws {
        let runner = FakeRunner()
        runner.respond(["system", "status", "--format", "json"], exitCode: 1, stdout: try fixture("status-stopped.json"))
        #expect(try await makeEngine(runner).status() == .stopped)
        runner.respond(["system", "status", "--format", "json"], exitCode: 1, stdout: Data(#"{"status":"unregistered"}"#.utf8))
        #expect(try await makeEngine(runner).status() == .unregistered)
    }

    @Test func failuresCarryTheCLIMessage() async throws {
        let runner = FakeRunner()
        runner.respond(["delete", "web"], exitCode: 1, stderr: "Error: container web is running\n")
        await #expect(throws: CLIError.failed(arguments: ["delete", "web"], exitCode: 1, message: "Error: container web is running")) {
            try await makeEngine(runner).delete(["web"])
        }
        let error = CLIError.failed(arguments: [], exitCode: 1, message: "Error: container web is running")
        #expect(error.errorDescription == "Container web is running")
    }

    @Test func detectsEngineNotRunning() async throws {
        let runner = FakeRunner()
        runner.respond(["list", "--format", "json", "--all"], exitCode: 1, stderr: "Error: XPC connection error: Connection invalid")
        await #expect(throws: CLIError.engineNotRunning) {
            try await makeEngine(runner).containers()
        }
    }

    @Test func buildsArguments() async throws {
        let runner = FakeRunner()
        let engine = makeEngine(runner)
        try await engine.startEngine()
        try await engine.stop(["a", "b"], timeout: 10)
        try await engine.delete(["a"], force: true)
        try await engine.delete([])
        try await engine.createVolume(name: "data", size: "10G", labels: ["b": "2", "a": "1"])
        try await engine.createNetwork(name: "backend", subnet: "10.0.0.0/24", hostOnly: true)
        try await engine.pruneImages(all: true)
        #expect(runner.calls == [
            ["system", "start", "--enable-kernel-install"],
            ["stop", "--time", "10", "a", "b"],
            ["delete", "--force", "a"],
            ["volume", "create", "-s", "10G", "--label", "a=1", "--label", "b=2", "data"],
            ["network", "create", "--subnet", "10.0.0.0/24", "--internal", "backend"],
            ["image", "prune", "--all"],
        ])
    }

    @Test func runReturnsTheNewID() async throws {
        let runner = FakeRunner()
        var config = RunConfiguration(image: "nginx")
        config.name = "web"
        runner.respond(config.arguments(), stdout: Data("web\n".utf8))
        #expect(try await makeEngine(runner).run(config) == "web")
    }
}

@Suite struct RunConfigurationTests {
    @Test func minimal() {
        #expect(RunConfiguration(image: "alpine").arguments() == ["run", "--detach", "alpine"])
    }

    @Test func full() {
        var config = RunConfiguration(image: "nginx:latest")
        config.name = " web "
        config.command = #"sh -c "echo 'hi there' && sleep 1""#
        config.ports = [.init(hostPort: "8080", containerPort: "80"), .init(containerPort: "53", proto: "udp"), .init()]
        config.mounts = [.init(source: "site", destination: "/usr/share/nginx/html", readOnly: true), .init(source: "x")]
        config.environment = [.init(key: "A", value: "1 2"), .init(key: " ", value: "ignored")]
        config.labels = [.init(key: "app", value: "web")]
        config.cpus = 2
        config.memory = "1G"
        config.network = "backend"
        config.removeWhenStopped = true
        #expect(config.arguments() == [
            "run", "--detach", "--name", "web", "--rm", "--cpus", "2", "--memory", "1G", "--network", "backend",
            "--publish", "8080:80", "--publish", "53:53/udp",
            "--volume", "site:/usr/share/nginx/html:ro",
            "--env", "A=1 2", "--label", "app=web",
            "nginx:latest", "sh", "-c", "echo 'hi there' && sleep 1",
        ])
    }

    @Test func splitsCommandLines() {
        #expect(RunConfiguration.splitCommandLine("") == [])
        #expect(RunConfiguration.splitCommandLine("  a  b ") == ["a", "b"])
        #expect(RunConfiguration.splitCommandLine(#"a "b c" 'd e' f\ g """#) == ["a", "b c", "d e", "f g", ""])
    }
}

@Suite struct FileServiceTests {
    @Test func parsesListing() throws {
        let text = String(decoding: try fixture("listing.txt"), as: UTF8.self)
        let entries = FileService.parseListing(text, directory: "/home")
        #expect(entries.map(\.name) == ["etc", "lib64", ".profile", "a|b.txt"])
        #expect(entries[0].kind == .directory)
        #expect(entries[0].path == "/home/etc")
        #expect(entries[1].kind == .symlink)
        #expect(entries[1].isDirectoryLike)
        #expect(entries[2].size == 120)
        #expect(entries[2].isHidden)
        #expect(entries[3].kind == .file)
        #expect(entries[2].modified == Date(timeIntervalSince1970: 1_765_900_001))
    }

    @Test func joinsPaths() {
        #expect(FileService.join("/data", "/") == "/data")
        #expect(FileService.join("/data", "/a/b") == "/data/a/b")
        #expect(FileService.join("/", "a/../b/./c") == "/b/c")
        #expect(FileService.join("/data/", "../..") == "/")
    }

    @Test func helperNamesAreValid() {
        #expect(FileService.helperName(for: "site") == "containers-files-site")
        #expect(FileService.helperName(for: "!!!") == "containers-files-volume")
        #expect(FileService.helperName(for: String(repeating: "a", count: 300)).count <= 63)
    }

    @Test func listUsesExecWithTheRootPrefix() async throws {
        let runner = FakeRunner()
        let service = FileService(cli: ContainerCLI(executableURL: URL(fileURLWithPath: "/c"), runner: runner))
        _ = try await service.list(FileLocation(containerID: "h", root: "/data", isHelper: true), path: "/sub")
        #expect(runner.calls.first == ["exec", "h", "sh", "-c", FileService.listScript, "sh", "/data/sub"])
    }

    @Test func opensVolumeThroughRunningContainer() async throws {
        let runner = FakeRunner()
        let service = FileService(cli: ContainerCLI(executableURL: URL(fileURLWithPath: "/c"), runner: runner))
        let containers = try decode([ContainerSummary].self, "container-list.json")
        let location = try await service.open(volume: "site", containers: containers)
        #expect(location == FileLocation(containerID: "web", root: "/usr/share/nginx/html"))
        #expect(runner.calls.isEmpty)

        let helper = try await service.open(volume: "other", containers: containers)
        #expect(helper == FileLocation(containerID: "containers-files-other", root: "/data", isHelper: true))
        #expect(runner.calls.last?.contains("other:/data") == true)
    }
}

@Suite struct InstallerTests {
    @Test func picksSignedInstaller() throws {
        let release = try JSONDecoder().decode(CLIRelease.self, from: fixture("release.json"))
        #expect(release.version == "0.12.0")
        #expect(release.installerAsset?.name == "container-installer-signed.pkg")
    }

    @Test func comparesVersions() {
        #expect(InstallerService.isNewer("0.10.0", than: "0.9.1"))
        #expect(InstallerService.isNewer("1.0.0", than: "0.12.0"))
        #expect(!InstallerService.isNewer("0.12.0", than: "0.12.0"))
        #expect(!InstallerService.isNewer("0.11.0", than: "0.12.0-beta"))
    }

    @Test func checksSignatures() {
        let good = """
        Package "container-installer-signed.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Certificate Chain:
            1. Developer ID Installer: Apple Inc. (XXXXXXXXXX)
        """
        #expect(InstallerService.isTrustedSignature(good))
        let other = good.replacingOccurrences(of: "Apple Inc.", with: "Someone Else")
        #expect(!InstallerService.isTrustedSignature(other))
        #expect(!InstallerService.isTrustedSignature("Status: no signature"))
    }
}
