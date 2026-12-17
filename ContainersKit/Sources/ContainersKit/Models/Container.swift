import Foundation

public enum ContainerState: String, Codable, Sendable, CaseIterable, Comparable {
    case running
    case stopping
    case stopped
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ContainerState(rawValue: raw.lowercased()) ?? .unknown
    }

    public var isRunning: Bool { self == .running }

    private var sortOrder: Int {
        switch self {
        case .running: 0
        case .stopping: 1
        case .stopped: 2
        case .unknown: 3
        }
    }

    public static func < (lhs: ContainerState, rhs: ContainerState) -> Bool { lhs.sortOrder < rhs.sortOrder }
}

public struct PortMapping: Codable, Hashable, Sendable {
    public var hostAddress: String
    public var hostPort: Int
    public var containerPort: Int
    public var proto: String
    public var count: Int

    public init(hostAddress: String = "0.0.0.0", hostPort: Int, containerPort: Int, proto: String = "tcp", count: Int = 1) {
        self.hostAddress = hostAddress
        self.hostPort = hostPort
        self.containerPort = containerPort
        self.proto = proto
        self.count = count
    }

    enum CodingKeys: String, CodingKey { case hostAddress, hostPort, containerPort, proto, count }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostAddress = c.lenient(String.self, forKey: .hostAddress) ?? "0.0.0.0"
        hostPort = try c.decode(Int.self, forKey: .hostPort)
        containerPort = try c.decode(Int.self, forKey: .containerPort)
        proto = c.lenient(String.self, forKey: .proto) ?? "tcp"
        count = c.lenient(Int.self, forKey: .count) ?? 1
    }

    /// `8080→80/tcp`, or `8080-8082→80-82/tcp` for a range.
    public var displayString: String {
        let host = count > 1 ? "\(hostPort)-\(hostPort + count - 1)" : "\(hostPort)"
        let container = count > 1 ? "\(containerPort)-\(containerPort + count - 1)" : "\(containerPort)"
        return "\(host)→\(container)/\(proto)"
    }

    /// The URL to open in a browser for a TCP port.
    public var browserURL: URL? {
        guard proto == "tcp" else { return nil }
        let host = (hostAddress == "0.0.0.0" || hostAddress.isEmpty) ? "localhost" : hostAddress
        return URL(string: "http://\(host):\(hostPort)")
    }
}

public struct MountInfo: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case volume, bind, tmpfs, block, other
    }

    public var kind: Kind
    /// The volume name for volume mounts, otherwise the host path.
    public var source: String
    public var destination: String
    public var readOnly: Bool
}

public struct NetworkAttachment: Hashable, Sendable {
    public var network: String
    public var hostname: String
    /// The IPv4 address without its prefix length.
    public var ipv4Address: String
    public var ipv4Gateway: String
}

/// A container, decoded from `container list --all --format json` (`ManagedContainer`).
public struct ContainerSummary: Identifiable, Hashable, Sendable {
    public var id: String
    public var imageReference: String
    public var imageDigest: String
    public var os: String
    public var architecture: String
    public var state: ContainerState
    public var networks: [NetworkAttachment]
    public var cpus: Int
    public var memoryBytes: UInt64
    public var startedDate: Date?
    public var creationDate: Date?
    public var ports: [PortMapping]
    public var mounts: [MountInfo]
    public var labels: [String: String]
    public var command: [String]
    public var environment: [String]
    public var workingDirectory: String

    public var image: ImageReference { ImageReference(imageReference) }
    public var ipAddresses: [String] { networks.map(\.ipv4Address).filter { !$0.isEmpty } }
    public var volumeNames: [String] { mounts.filter { $0.kind == .volume }.map(\.source) }
}

extension ContainerSummary: Decodable {
    private enum Keys: String, CodingKey { case id, configuration, status }
    private enum ConfigKeys: String, CodingKey {
        case id, image, mounts, publishedPorts, labels, initProcess, platform, resources, creationDate
    }
    private enum ImageKeys: String, CodingKey { case reference, descriptor }
    private enum DescriptorKeys: String, CodingKey { case digest }
    private enum PlatformKeys: String, CodingKey { case os, architecture, variant }
    private enum ResourceKeys: String, CodingKey { case cpus, memoryInBytes }
    private enum ProcessKeys: String, CodingKey { case executable, arguments, environment, workingDirectory }
    private enum StatusKeys: String, CodingKey { case state, networks, startedDate }
    private enum AttachmentKeys: String, CodingKey {
        case network, hostname, ipv4Address, ipv4Gateway, address, gateway
    }
    private enum MountKeys: String, CodingKey { case type, source, destination, options }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        let config = try root.nestedContainer(keyedBy: ConfigKeys.self, forKey: .configuration)
        id = try config.decode(String.self, forKey: .id)

        if let image = try? config.nestedContainer(keyedBy: ImageKeys.self, forKey: .image) {
            imageReference = image.lenient(String.self, forKey: .reference) ?? ""
            let descriptor = try? image.nestedContainer(keyedBy: DescriptorKeys.self, forKey: .descriptor)
            imageDigest = descriptor?.lenient(String.self, forKey: .digest) ?? ""
        } else {
            imageReference = ""
            imageDigest = ""
        }

        if let platform = try? config.nestedContainer(keyedBy: PlatformKeys.self, forKey: .platform) {
            os = platform.lenient(String.self, forKey: .os) ?? "linux"
            architecture = platform.lenient(String.self, forKey: .architecture) ?? ""
        } else {
            os = "linux"
            architecture = ""
        }

        if let resources = try? config.nestedContainer(keyedBy: ResourceKeys.self, forKey: .resources) {
            cpus = resources.lenient(Int.self, forKey: .cpus) ?? 0
            memoryBytes = resources.lenient(UInt64.self, forKey: .memoryInBytes) ?? 0
        } else {
            cpus = 0
            memoryBytes = 0
        }

        if let process = try? config.nestedContainer(keyedBy: ProcessKeys.self, forKey: .initProcess) {
            let executable = process.lenient(String.self, forKey: .executable)
            let arguments = process.lenient([String].self, forKey: .arguments) ?? []
            command = (executable.map { [$0] } ?? []) + arguments
            environment = process.lenient([String].self, forKey: .environment) ?? []
            workingDirectory = process.lenient(String.self, forKey: .workingDirectory) ?? "/"
        } else {
            command = []
            environment = []
            workingDirectory = "/"
        }

        ports = config.lenient([PortMapping].self, forKey: .publishedPorts) ?? []
        labels = config.lenient([String: String].self, forKey: .labels) ?? [:]
        creationDate = config.lenient(Date.self, forKey: .creationDate)
        mounts = (config.lenient([JSONValue].self, forKey: .mounts) ?? []).compactMap(Self.mount)

        let status = try root.nestedContainer(keyedBy: StatusKeys.self, forKey: .status)
        state = status.lenient(ContainerState.self, forKey: .state) ?? .unknown
        startedDate = status.lenient(Date.self, forKey: .startedDate)
        networks = (status.lenient([JSONValue].self, forKey: .networks) ?? []).compactMap(Self.attachment)
    }

    private static func attachment(_ value: JSONValue) -> NetworkAttachment? {
        guard let network = value["network"]?.stringValue else { return nil }
        let cidr = value["ipv4Address"]?.stringValue ?? value["address"]?.stringValue ?? ""
        let gateway = value["ipv4Gateway"]?.stringValue ?? value["gateway"]?.stringValue ?? ""
        return NetworkAttachment(
            network: network,
            hostname: value["hostname"]?.stringValue ?? "",
            ipv4Address: String(cidr.split(separator: "/").first ?? ""),
            ipv4Gateway: gateway)
    }

    /// Mount types are a Swift enum with associated values: `{"volume": {"name": ...}}`,
    /// `{"virtiofs": {}}`, `{"tmpfs": {}}` or `{"block": {...}}`.
    private static func mount(_ value: JSONValue) -> MountInfo? {
        guard let destination = value["destination"]?.stringValue else { return nil }
        let source = value["source"]?.stringValue ?? ""
        var readOnly = false
        if case .array(let options) = value["options"] {
            readOnly = options.contains(.string("ro"))
        }
        switch value["type"]?.enumCase {
        case "volume":
            let name = value["type"]?["volume"]?["name"]?.stringValue ?? source
            return MountInfo(kind: .volume, source: name, destination: destination, readOnly: readOnly)
        case "virtiofs":
            return MountInfo(kind: .bind, source: source, destination: destination, readOnly: readOnly)
        case "tmpfs":
            return MountInfo(kind: .tmpfs, source: "tmpfs", destination: destination, readOnly: readOnly)
        case "block":
            return MountInfo(kind: .block, source: source, destination: destination, readOnly: readOnly)
        default:
            return MountInfo(kind: .other, source: source, destination: destination, readOnly: readOnly)
        }
    }
}

/// One sample from `container stats --no-stream --format json`.
public struct ContainerStats: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var memoryUsageBytes: UInt64?
    public var memoryLimitBytes: UInt64?
    /// CPU use as a percentage of one core, computed by the CLI between samples.
    public var cpuUtilization: Double?
    public var cpuUsageUsec: UInt64?
    public var networkRxBytes: UInt64?
    public var networkTxBytes: UInt64?
    public var blockReadBytes: UInt64?
    public var blockWriteBytes: UInt64?
    public var numProcesses: UInt64?
}
