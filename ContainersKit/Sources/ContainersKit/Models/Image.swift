import Foundation

/// A parsed image reference such as `docker.io/library/alpine:3.20` or `ghcr.io/org/app@sha256:…`.
public struct ImageReference: Hashable, Sendable {
    public var raw: String
    /// The registry host, e.g. `docker.io` or `localhost:5000`.
    public var registry: String
    /// The repository path without the registry, e.g. `library/alpine`.
    public var repository: String
    public var tag: String?
    public var digest: String?

    public init(_ raw: String) {
        self.raw = raw
        var rest = raw
        if let at = rest.firstIndex(of: "@") {
            digest = String(rest[rest.index(after: at)...])
            rest = String(rest[..<at])
        } else {
            digest = nil
        }
        // A tag is a colon after the last slash; a colon before it belongs to a registry port.
        let lastSlash = rest.lastIndex(of: "/")
        if let colon = rest.lastIndex(of: ":"), lastSlash.map({ colon > $0 }) ?? true {
            tag = String(rest[rest.index(after: colon)...])
            rest = String(rest[..<colon])
        } else {
            tag = nil
        }
        let parts = rest.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0].contains(".") || parts[0].contains(":") || parts[0] == "localhost" {
            registry = parts[0]
            repository = parts[1]
        } else {
            registry = "docker.io"
            repository = parts.count == 1 && !rest.contains("/") ? "library/\(rest)" : rest
        }
        if tag == nil && digest == nil { tag = "latest" }
    }

    public var isDockerHub: Bool { registry == "docker.io" || registry == "registry-1.docker.io" }

    /// The short name people type: `alpine`, `nginx`, `ghcr.io/org/app`.
    public var name: String {
        if isDockerHub {
            return repository.hasPrefix("library/") ? String(repository.dropFirst("library/".count)) : repository
        }
        return "\(registry)/\(repository)"
    }

    /// `alpine:3.20`, or `alpine@sha256:1234567890ab` for a digest reference.
    public var displayName: String {
        if let tag { return "\(name):\(tag)" }
        if let digest { return "\(name)@\(ImageSummary.shortDigest(digest))" }
        return name
    }
}

/// An image, decoded from `container image list --format json` (`ImageResource`).
public struct ImageSummary: Identifiable, Hashable, Sendable {
    public struct Variant: Hashable, Sendable {
        public var os: String
        public var architecture: String
        public var variant: String?
        public var digest: String
        public var size: Int64

        public var platform: String {
            [os, architecture, variant].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
        }
    }

    /// The manifest digest without the `sha256:` prefix.
    public var id: String
    public var reference: String
    public var digest: String
    public var mediaType: String
    public var indexSize: Int64
    public var creationDate: Date?
    public var variants: [Variant]

    public var parsedReference: ImageReference { ImageReference(reference) }
    public var shortID: String { String(id.prefix(12)) }

    /// The size of the variant that runs on this Mac (arm64), else the largest variant.
    public var size: Int64 {
        let runnable = variants.filter { $0.os == "linux" && $0.architecture == "arm64" }
        if let match = runnable.max(by: { $0.size < $1.size }) { return match.size }
        return variants.map(\.size).max() ?? indexSize
    }

    public var platforms: [String] { variants.map(\.platform) }

    public static func shortDigest(_ digest: String) -> String {
        let hex = digest.split(separator: ":").last.map(String.init) ?? digest
        return String(hex.prefix(12))
    }
}

extension ImageSummary: Decodable {
    private enum Keys: String, CodingKey { case id, configuration, variants }
    private enum ConfigKeys: String, CodingKey { case name, creationDate, descriptor }
    private enum DescriptorKeys: String, CodingKey { case digest, mediaType, size }
    private enum VariantKeys: String, CodingKey { case platform, digest, size }
    private enum PlatformKeys: String, CodingKey { case os, architecture, variant }

    private struct DecodedVariant: Decodable {
        var value: Variant?
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: VariantKeys.self) else { return }
            let platform = try? c.nestedContainer(keyedBy: PlatformKeys.self, forKey: .platform)
            value = Variant(
                os: platform?.lenient(String.self, forKey: .os) ?? "",
                architecture: platform?.lenient(String.self, forKey: .architecture) ?? "",
                variant: platform?.lenient(String.self, forKey: .variant),
                digest: c.lenient(String.self, forKey: .digest) ?? "",
                size: c.lenient(Int64.self, forKey: .size) ?? 0)
        }
    }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        let config = try root.nestedContainer(keyedBy: ConfigKeys.self, forKey: .configuration)
        reference = try config.decode(String.self, forKey: .name)
        creationDate = config.lenient(Date.self, forKey: .creationDate)
        let descriptor = try? config.nestedContainer(keyedBy: DescriptorKeys.self, forKey: .descriptor)
        digest = descriptor?.lenient(String.self, forKey: .digest) ?? ""
        mediaType = descriptor?.lenient(String.self, forKey: .mediaType) ?? ""
        indexSize = descriptor?.lenient(Int64.self, forKey: .size) ?? 0
        id = root.lenient(String.self, forKey: .id)
            ?? (digest.split(separator: ":").last.map(String.init) ?? digest)
        variants = (root.lenient([DecodedVariant].self, forKey: .variants) ?? [])
            .compactMap(\.value)
            // Attestation manifests show up as "unknown/unknown"; hide them.
            .filter { $0.os != "unknown" && $0.architecture != "unknown" }
    }
}
