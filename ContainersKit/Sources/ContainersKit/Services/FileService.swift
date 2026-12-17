import Foundation

/// One entry in a directory inside a container.
public struct FileEntry: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case file, directory, symlink, other
    }

    public var name: String
    /// The absolute path inside the container.
    public var path: String
    public var kind: Kind
    /// For a symlink, whether it points at a directory (so it can be opened).
    public var isDirectoryLike: Bool
    public var size: Int64
    public var modified: Date
    public var permissions: String

    public var id: String { path }
    public var isHidden: Bool { name.hasPrefix(".") }
}

/// Where the file browser is looking: a container, and the path prefix to show as its root.
public struct FileLocation: Hashable, Sendable {
    public var containerID: String
    /// The path inside the container that the browser treats as `/`.
    public var root: String
    /// Set when the container was started just for browsing and must be stopped afterwards.
    public var isHelper: Bool

    public init(containerID: String, root: String = "/", isHelper: Bool = false) {
        self.containerID = containerID
        self.root = root
        self.isHelper = isHelper
    }
}

/// Browses and transfers files inside containers, and inside volumes through a helper container.
///
/// Listing runs a small POSIX shell script with `container exec`, so it works with BusyBox and
/// GNU coreutils. Transfers use `container copy`.
public struct FileService: Sendable {
    public let cli: ContainerCLI
    /// The image used for helper containers that mount a volume.
    public var helperImage: String

    public static let helperLabel = "app.containers.helper"

    public init(cli: ContainerCLI, helperImage: String = "docker.io/library/alpine:latest") {
        self.cli = cli
        self.helperImage = helperImage
    }

    /// Prints `size|mtime|permissions|type|isDir|name` for every entry in `$1`.
    static let listScript = #"""
    cd -- "$1" 2>/dev/null || { echo "No such directory: $1" >&2; exit 2; }
    for f in .* *; do
      case "$f" in .|..) continue ;; esac
      [ -e "$f" ] || [ -L "$f" ] || continue
      if [ -d "$f" ]; then d=1; else d=0; fi
      printf '%s|%s|%s\n' "$(stat -c '%s|%Y|%A|%F' -- "$f" 2>/dev/null || echo '0|0|?|unknown')" "$d" "$f"
    done
    """#

    public func list(_ location: FileLocation, path: String) async throws -> [FileEntry] {
        let absolute = Self.join(location.root, path)
        let output = try await cli.run(["exec", location.containerID, "sh", "-c", Self.listScript, "sh", absolute])
        return Self.parseListing(String(decoding: output, as: UTF8.self), directory: path)
    }

    static func parseListing(_ text: String, directory: String) -> [FileEntry] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let fields = line.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false)
            guard fields.count == 6 else { return nil }
            let name = String(fields[5])
            let type = String(fields[3])
            let kind: FileEntry.Kind
            switch type {
            case "directory": kind = .directory
            case "symbolic link": kind = .symlink
            case "regular file", "regular empty file": kind = .file
            default: kind = .other
            }
            return FileEntry(
                name: name,
                path: join(directory, name),
                kind: kind,
                isDirectoryLike: kind == .directory || fields[4] == "1",
                size: Int64(fields[0]) ?? 0,
                modified: Date(timeIntervalSince1970: TimeInterval(fields[1]) ?? 0),
                permissions: String(fields[2]))
        }
        .sorted { lhs, rhs in
            if lhs.isDirectoryLike != rhs.isDirectoryLike { return lhs.isDirectoryLike }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Copies a file or folder out of the container into a folder on the Mac.
    public func download(_ location: FileLocation, path: String, to localDirectory: URL) async throws {
        let source = "\(location.containerID):\(Self.join(location.root, path))"
        try await cli.run(["copy", source, localDirectory.path], timeout: .seconds(1800))
    }

    /// Copies a file or folder from the Mac into a directory in the container.
    public func upload(_ localItem: URL, to location: FileLocation, directory: String) async throws {
        let target = Self.join(location.root, directory)
        let destination = "\(location.containerID):\(target.hasSuffix("/") ? target : target + "/")"
        try await cli.run(["copy", localItem.path, destination], timeout: .seconds(1800))
    }

    public func delete(_ location: FileLocation, paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        let absolute = paths.map { Self.join(location.root, $0) }
        try await cli.run(["exec", location.containerID, "rm", "-rf", "--"] + absolute)
    }

    public func makeDirectory(_ location: FileLocation, path: String) async throws {
        try await cli.run(["exec", location.containerID, "mkdir", "-p", "--", Self.join(location.root, path)])
    }

    /// Reads up to `limit` bytes of a file, for previews.
    public func read(_ location: FileLocation, path: String, limit: Int = 1_000_000) async throws -> Data {
        try await cli.run(["exec", location.containerID, "head", "-c", String(limit), "--", Self.join(location.root, path)])
    }

    /// Finds a way to browse a volume. If a running container already mounts it, that container
    /// is used. Otherwise a small helper container is started with the volume at `/data`.
    public func open(volume: String, containers: [ContainerSummary]) async throws -> FileLocation {
        for container in containers where container.state.isRunning {
            if let mount = container.mounts.first(where: { $0.kind == .volume && $0.source == volume }) {
                return FileLocation(containerID: container.id, root: mount.destination)
            }
        }
        let name = Self.helperName(for: volume)
        // Remove a helper left over from an earlier session.
        _ = try? await cli.runUnchecked(["delete", "--force", name])
        try await cli.run([
            "run", "--detach", "--rm", "--name", name,
            "--label", "\(Self.helperLabel)=1",
            "--volume", "\(volume):/data",
            helperImage, "sleep", "86400",
        ])
        return FileLocation(containerID: name, root: "/data", isHelper: true)
    }

    /// Stops a helper container started by `open(volume:containers:)`.
    public func close(_ location: FileLocation) async {
        guard location.isHelper else { return }
        _ = try? await cli.runUnchecked(["delete", "--force", location.containerID])
    }

    static func helperName(for volume: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        let cleaned = String(volume.filter { allowed.contains($0) }.prefix(40))
        return "containers-files-\(cleaned.isEmpty ? "volume" : cleaned)"
    }

    /// Joins paths the way the browser shows them, always absolute and without `//`.
    static func join(_ base: String, _ path: String) -> String {
        let parts = (base.split(separator: "/") + path.split(separator: "/")).filter { $0 != "." }
        var stack: [Substring] = []
        for part in parts {
            if part == ".." { _ = stack.popLast() } else { stack.append(part) }
        }
        return "/" + stack.joined(separator: "/")
    }
}
