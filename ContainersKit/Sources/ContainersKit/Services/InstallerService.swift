import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A release of Apple's `container` tool on GitHub.
public struct CLIRelease: Decodable, Hashable, Sendable {
    public struct Asset: Decodable, Hashable, Sendable {
        public var name: String
        public var size: Int64
        public var browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    public var tagName: String
    public var name: String?
    public var htmlURL: URL?
    public var prerelease: Bool
    public var assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case prerelease
        case assets
    }

    /// The version without a leading `v`.
    public var version: String {
        tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
    }

    /// The signed installer package. Older releases use a versioned file name.
    public var installerAsset: Asset? {
        assets.first { $0.name == "container-installer-signed.pkg" }
            ?? assets.first { $0.name.hasSuffix("-installer-signed.pkg") }
    }
}

/// Downloads and installs Apple's `container` tool.
///
/// The package is opened in macOS Installer, which asks for the administrator password itself.
/// This app never runs anything with elevated privileges.
public struct InstallerService: Sendable {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/apple/container/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/apple/container/releases")!

    public let runner: any CommandRunning
    public let session: URLSession

    public init(runner: any CommandRunning = ProcessRunner(), session: URLSession = .shared) {
        self.runner = runner
        self.session = session
    }

    public func latestRelease() async throws -> CLIRelease {
        var request = URLRequest(url: Self.latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Containers-App", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallerError.http(http.statusCode)
        }
        return try JSONDecoder().decode(CLIRelease.self, from: data)
    }

    /// Downloads the installer package to a temporary folder.
    public func download(_ asset: CLIRelease.Asset) async throws -> URL {
        let (temporary, response) = try await session.download(from: asset.browserDownloadURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallerError.http(http.statusCode)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ContainersInstaller", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(asset.name)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    /// Checks that the package carries a valid signature from Apple.
    public func verifySignature(of package: URL) async throws {
        let result = try await runner.run(
            URL(fileURLWithPath: "/usr/sbin/pkgutil"), arguments: ["--check-signature", package.path], stdin: nil)
        guard result.exitCode == 0, Self.isTrustedSignature(result.stdoutString) else {
            throw InstallerError.untrustedPackage(result.stdoutString)
        }
    }

    static func isTrustedSignature(_ output: String) -> Bool {
        let signed = output.contains("Status: signed by a developer certificate issued by Apple")
            || output.contains("Status: signed Apple Software")
            || output.contains("Status: signed by a certificate trusted")
        let byApple = output.contains("Apple Inc.") || output.contains("Apple Software")
        return signed && byApple && !output.contains("no signature")
    }

    /// Opens the package in macOS Installer.
    public func openInstaller(_ package: URL) async throws {
        let result = try await runner.run(
            URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-a", "Installer", package.path], stdin: nil)
        guard result.exitCode == 0 else {
            throw InstallerError.couldNotOpenInstaller(result.stderrString)
        }
    }

    /// Compares dotted version strings numerically (`0.10.0` > `0.9.1`).
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            let core = version.split(separator: "-").first.map(String.init) ?? version
            return core.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }
}

public enum InstallerError: Error, LocalizedError, Equatable {
    case http(Int)
    case noInstallerAsset
    case untrustedPackage(String)
    case couldNotOpenInstaller(String)

    public var errorDescription: String? {
        switch self {
        case .http(let status): "GitHub returned an error (HTTP \(status)). Try again later."
        case .noInstallerAsset: "The latest release has no installer package."
        case .untrustedPackage: "The downloaded package isn't signed by Apple, so it wasn't opened."
        case .couldNotOpenInstaller(let message): "Couldn't open Installer: \(message)"
        }
    }
}
