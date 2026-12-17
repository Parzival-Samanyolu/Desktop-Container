import Foundation

/// The engine's state, from `container system status --format json`.
public enum EngineStatus: Hashable, Sendable {
    case running(SystemInfo)
    /// The API server is registered with launchd but doesn't answer.
    case stopped
    /// `container system start` has never been run, or the engine was stopped.
    case unregistered

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var info: SystemInfo? {
        if case .running(let info) = self { return info }
        return nil
    }
}

public struct SystemInfo: Decodable, Hashable, Sendable {
    public struct Component: Decodable, Hashable, Sendable {
        public var version: String
        public var build: String?
        public var commit: String?
        public var appName: String?
    }

    public struct Host: Decodable, Hashable, Sendable {
        public var architecture: String
        public var operatingSystem: String
        public var cpus: Int
    }

    public struct Paths: Decodable, Hashable, Sendable {
        public var appRoot: String
        public var installRoot: String
        public var logRoot: String?
    }

    public struct Resources: Decodable, Hashable, Sendable {
        public var containersTotal: Int
        public var containersRunning: Int
        public var images: Int?
    }

    public var status: String
    public var client: Component?
    public var server: Component?
    public var host: Host?
    public var paths: Paths?
    public var resources: Resources?
}

/// One component in `container system version --format json`.
public struct VersionInfo: Decodable, Hashable, Sendable {
    public var version: String
    public var buildType: String?
    public var commit: String?
    public var appName: String
}

/// `container system df --format json`.
public struct DiskUsage: Decodable, Hashable, Sendable {
    public struct Category: Decodable, Hashable, Sendable {
        public var total: Int
        public var active: Int
        public var sizeInBytes: UInt64
        public var reclaimable: UInt64

        public init(total: Int, active: Int, sizeInBytes: UInt64, reclaimable: UInt64) {
            self.total = total
            self.active = active
            self.sizeInBytes = sizeInBytes
            self.reclaimable = reclaimable
        }
    }

    public var images: Category
    public var containers: Category
    public var volumes: Category

    public init(images: Category, containers: Category, volumes: Category) {
        self.images = images
        self.containers = containers
        self.volumes = volumes
    }

    public var totalBytes: UInt64 { images.sizeInBytes + containers.sizeInBytes + volumes.sizeInBytes }
    public var reclaimableBytes: UInt64 { images.reclaimable + containers.reclaimable + volumes.reclaimable }
}
