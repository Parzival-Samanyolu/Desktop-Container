import Foundation

/// Typed operations on top of the `container` CLI.
public struct ContainerEngine: Sendable {
    public let cli: ContainerCLI

    public init(cli: ContainerCLI) {
        self.cli = cli
    }

    // MARK: System

    public func status() async throws -> EngineStatus {
        let result = try await cli.runUnchecked(["system", "status", "--format", "json"], timeout: .seconds(15))
        // `system status` exits with 1 when the engine is down but still prints JSON.
        if let info = try? ContainerCLI.decode(SystemInfo.self, from: result.stdout, arguments: []) {
            switch info.status {
            case "running": return .running(info)
            case "unregistered": return .unregistered
            default: return .stopped
            }
        }
        if result.exitCode == 0 {
            // An older CLI without JSON status output: assume it's up.
            return .running(SystemInfo(status: "running"))
        }
        let text = (result.stdoutString + result.stderrString).lowercased()
        return text.contains("not registered") ? .unregistered : .stopped
    }

    public func versions() async throws -> [VersionInfo] {
        try await cli.decode([VersionInfo].self, ["system", "version", "--format", "json"])
    }

    /// Starts the engine. With `installKernel`, downloads the default Linux kernel without prompting.
    public func startEngine(installKernel: Bool = true) async throws {
        var arguments = ["system", "start"]
        arguments.append(installKernel ? "--enable-kernel-install" : "--disable-kernel-install")
        // The first start downloads a kernel, which can take a while.
        try await cli.run(arguments, timeout: .seconds(600))
    }

    public func stopEngine() async throws {
        try await cli.run(["system", "stop"], timeout: .seconds(120))
    }

    public func diskUsage() async throws -> DiskUsage {
        try await cli.decode(DiskUsage.self, ["system", "df", "--format", "json"])
    }

    /// Streams the engine's own log.
    public func systemLogs(follow: Bool) -> AsyncThrowingStream<String, Error> {
        cli.lines(["system", "logs"] + (follow ? ["--follow"] : []))
    }

    // MARK: Containers

    public func containers(includeStopped: Bool = true) async throws -> [ContainerSummary] {
        var arguments = ["list", "--format", "json"]
        if includeStopped { arguments.append("--all") }
        return try await cli.decode([ContainerSummary].self, arguments)
    }

    /// Creates and starts a container in the background. Returns its ID.
    @discardableResult
    public func run(_ configuration: RunConfiguration) async throws -> String {
        // `run` pulls the image first when it's missing.
        let output = try await cli.run(configuration.arguments(), timeout: .seconds(900))
        let id = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return id.split(separator: "\n").last.map(String.init) ?? id
    }

    public func start(_ id: String) async throws {
        try await cli.run(["start", id])
    }

    public func stop(_ ids: [String], timeout: Int? = nil) async throws {
        guard !ids.isEmpty else { return }
        var arguments = ["stop"]
        if let timeout { arguments += ["--time", String(timeout)] }
        try await cli.run(arguments + ids)
    }

    public func kill(_ ids: [String], signal: String = "KILL") async throws {
        guard !ids.isEmpty else { return }
        try await cli.run(["kill", "--signal", signal] + ids)
    }

    public func restart(_ id: String) async throws {
        try await stop([id])
        try await start(id)
    }

    public func delete(_ ids: [String], force: Bool = false) async throws {
        guard !ids.isEmpty else { return }
        try await cli.run(["delete"] + (force ? ["--force"] : []) + ids)
    }

    /// Removes all stopped containers.
    public func pruneContainers() async throws {
        try await cli.run(["prune"])
    }

    /// The full `inspect` output, pretty-printed.
    public func inspectContainer(_ id: String) async throws -> String {
        JSON.prettyPrinted(try await cli.run(["inspect", id]))
    }

    public func logs(_ id: String, follow: Bool, tail: Int? = nil, boot: Bool = false) -> AsyncThrowingStream<String, Error> {
        var arguments = ["logs"]
        if follow { arguments.append("--follow") }
        if let tail { arguments += ["-n", String(tail)] }
        if boot { arguments.append("--boot") }
        return cli.lines(arguments + [id])
    }

    /// One stats sample for each given container (all running containers when empty).
    public func stats(_ ids: [String] = []) async throws -> [ContainerStats] {
        try await cli.decode([ContainerStats].self, ["stats", "--no-stream", "--format", "json"] + ids)
    }

    /// The arguments for an interactive shell, for use with a terminal view.
    public func shellArguments(_ id: String, shell: String = "/bin/sh") -> [String] {
        ["exec", "--interactive", "--tty", id, shell]
    }

    // MARK: Images

    public func images() async throws -> [ImageSummary] {
        try await cli.decode([ImageSummary].self, ["image", "list", "--format", "json"])
    }

    /// Pulls an image, streaming the CLI's progress output.
    public func pull(_ reference: String, platform: String? = nil) -> AsyncThrowingStream<String, Error> {
        var arguments = ["image", "pull", "--progress", "plain"]
        if let platform, !platform.isEmpty { arguments += ["--platform", platform] }
        return cli.lines(arguments + [reference])
    }

    public func deleteImages(_ references: [String]) async throws {
        guard !references.isEmpty else { return }
        try await cli.run(["image", "delete"] + references)
    }

    /// Removes dangling images, or every image no container uses when `all` is set.
    public func pruneImages(all: Bool) async throws {
        try await cli.run(["image", "prune"] + (all ? ["--all"] : []))
    }

    public func inspectImage(_ reference: String) async throws -> String {
        JSON.prettyPrinted(try await cli.run(["image", "inspect", reference]))
    }

    public func tag(_ source: String, as target: String) async throws {
        try await cli.run(["image", "tag", source, target])
    }

    // MARK: Volumes

    public func volumes() async throws -> [VolumeSummary] {
        try await cli.decode([VolumeSummary].self, ["volume", "list", "--format", "json"])
    }

    /// Creates a volume. `size` uses the CLI's syntax, e.g. `10G`.
    public func createVolume(name: String, size: String? = nil, labels: [String: String] = [:]) async throws {
        var arguments = ["volume", "create"]
        if let size, !size.isEmpty { arguments += ["-s", size] }
        for (key, value) in labels.sorted(by: { $0.key < $1.key }) { arguments += ["--label", "\(key)=\(value)"] }
        try await cli.run(arguments + [name])
    }

    public func deleteVolumes(_ names: [String]) async throws {
        guard !names.isEmpty else { return }
        try await cli.run(["volume", "delete"] + names)
    }

    public func pruneVolumes() async throws {
        try await cli.run(["volume", "prune"])
    }

    public func inspectVolume(_ name: String) async throws -> String {
        JSON.prettyPrinted(try await cli.run(["volume", "inspect", name]))
    }

    // MARK: Networks

    public func networks() async throws -> [NetworkSummary] {
        try await cli.decode([NetworkSummary].self, ["network", "list", "--format", "json"])
    }

    public func createNetwork(name: String, subnet: String? = nil, hostOnly: Bool = false) async throws {
        var arguments = ["network", "create"]
        if let subnet, !subnet.isEmpty { arguments += ["--subnet", subnet] }
        if hostOnly { arguments.append("--internal") }
        try await cli.run(arguments + [name])
    }

    public func deleteNetworks(_ names: [String]) async throws {
        guard !names.isEmpty else { return }
        try await cli.run(["network", "delete"] + names)
    }

    public func pruneNetworks() async throws {
        try await cli.run(["network", "prune"])
    }

    public func inspectNetwork(_ name: String) async throws -> String {
        JSON.prettyPrinted(try await cli.run(["network", "inspect", name]))
    }
}
