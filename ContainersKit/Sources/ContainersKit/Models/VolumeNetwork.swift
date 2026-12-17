import Foundation

public enum ResourceLabel {
    public static let role = "com.apple.container.resource.role"
    public static let builtinRole = "builtin"
    public static let anonymousVolume = "com.apple.container.resource.anonymous"
}

/// A volume, decoded from `container volume list --format json` (`VolumeResource`).
public struct VolumeSummary: Identifiable, Hashable, Sendable {
    public var name: String
    public var driver: String
    public var format: String
    /// The disk image backing the volume on the Mac.
    public var source: String
    public var creationDate: Date?
    public var labels: [String: String]
    public var options: [String: String]
    /// The maximum size of the volume, if one was set.
    public var sizeInBytes: UInt64?

    public var id: String { name }
    public var isAnonymous: Bool { labels[ResourceLabel.anonymousVolume] != nil }
}

extension VolumeSummary: Decodable {
    private enum Keys: String, CodingKey { case configuration }
    private enum ConfigKeys: String, CodingKey {
        case name, driver, format, source, creationDate, createdAt, labels, options, sizeInBytes
    }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        let c = try root.nestedContainer(keyedBy: ConfigKeys.self, forKey: .configuration)
        name = try c.decode(String.self, forKey: .name)
        driver = c.lenient(String.self, forKey: .driver) ?? "local"
        format = c.lenient(String.self, forKey: .format) ?? "ext4"
        source = c.lenient(String.self, forKey: .source) ?? ""
        creationDate = c.lenient(Date.self, forKey: .creationDate) ?? c.lenient(Date.self, forKey: .createdAt)
        labels = c.lenient([String: String].self, forKey: .labels) ?? [:]
        options = c.lenient([String: String].self, forKey: .options) ?? [:]
        sizeInBytes = c.lenient(UInt64.self, forKey: .sizeInBytes)
    }
}

/// A network, decoded from `container network list --format json` (`NetworkResource`).
public struct NetworkSummary: Identifiable, Hashable, Sendable {
    public var name: String
    public var mode: String
    public var creationDate: Date?
    public var ipv4Subnet: String?
    public var ipv4Gateway: String?
    public var ipv6Subnet: String?
    public var plugin: String
    public var labels: [String: String]
    public var options: [String: String]

    public var id: String { name }
    /// The default network that `container` creates itself. It can't be deleted.
    public var isBuiltin: Bool { labels[ResourceLabel.role] == ResourceLabel.builtinRole }
}

extension NetworkSummary: Decodable {
    private enum Keys: String, CodingKey { case configuration, status }
    private enum ConfigKeys: String, CodingKey {
        case name, id, mode, creationDate, ipv4Subnet, subnet, ipv6Subnet, plugin, labels, options
    }
    private enum StatusKeys: String, CodingKey { case ipv4Subnet, ipv4Gateway, ipv6Subnet, address, gateway }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        let c = try root.nestedContainer(keyedBy: ConfigKeys.self, forKey: .configuration)
        name = try c.lenient(String.self, forKey: .name) ?? c.decode(String.self, forKey: .id)
        mode = c.lenient(String.self, forKey: .mode) ?? "nat"
        creationDate = c.lenient(Date.self, forKey: .creationDate)
        plugin = c.lenient(String.self, forKey: .plugin) ?? "container-network-vmnet"
        labels = c.lenient([String: String].self, forKey: .labels) ?? [:]
        options = c.lenient([String: String].self, forKey: .options) ?? [:]
        let configSubnet = c.lenient(String.self, forKey: .ipv4Subnet) ?? c.lenient(String.self, forKey: .subnet)
        let configV6 = c.lenient(String.self, forKey: .ipv6Subnet)

        let status = try? root.nestedContainer(keyedBy: StatusKeys.self, forKey: .status)
        ipv4Subnet = status?.lenient(String.self, forKey: .ipv4Subnet)
            ?? status?.lenient(String.self, forKey: .address) ?? configSubnet
        ipv4Gateway = status?.lenient(String.self, forKey: .ipv4Gateway)
            ?? status?.lenient(String.self, forKey: .gateway)
        ipv6Subnet = status?.lenient(String.self, forKey: .ipv6Subnet) ?? configV6
    }
}
