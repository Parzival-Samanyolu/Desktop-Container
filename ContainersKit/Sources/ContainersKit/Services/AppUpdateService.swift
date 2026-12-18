import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A release of this app on GitHub.
public struct AppRelease: Decodable, Hashable, Sendable {
    public var tagName: String
    public var name: String?
    public var body: String?
    public var htmlURL: URL?
    public var draft: Bool
    public var prerelease: Bool
    public var publishedAt: Date?
    public var assets: [CLIRelease.Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        htmlURL = try c.decodeIfPresent(URL.self, forKey: .htmlURL)
        draft = try c.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        prerelease = try c.decodeIfPresent(Bool.self, forKey: .prerelease) ?? false
        assets = try c.decodeIfPresent([CLIRelease.Asset].self, forKey: .assets) ?? []
        if let text = try c.decodeIfPresent(String.self, forKey: .publishedAt) {
            publishedAt = ISO8601DateFormatter().date(from: text)
        } else {
            publishedAt = nil
        }
    }

    /// The version without a leading `v`.
    public var version: String {
        tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
    }

    /// The zipped app.
    public var appAsset: CLIRelease.Asset? {
        assets.first { $0.name == AppUpdateService.assetName }
    }

    /// The SHA-256 of the zip, which the release workflow writes into the notes.
    public var expectedSHA256: String? {
        guard let body else { return nil }
        return Self.sha256(in: body)
    }

    /// The release notes without the checksum line.
    public var notes: String {
        (body ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("SHA-256 of") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sha256(in text: String) -> String? {
        for line in text.split(separator: "\n") where line.contains("SHA-256 of \(AppUpdateService.assetName)") {
            let hex = line.lowercased().split(whereSeparator: { !$0.isHexDigit }).first { $0.count == 64 }
            if let hex { return String(hex) }
        }
        return nil
    }
}

/// Finds and downloads new versions of this app from its GitHub releases.
///
/// The app is ad-hoc signed, so there is no Apple signature to check. Each download is
/// checked against the SHA-256 published with its release instead.
public struct AppUpdateService: Sendable {
    public static let releasesURL = URL(
        string: "https://api.github.com/repos/Parzival-Samanyolu/Desktop-Container/releases?per_page=20")!
    public static let releasesPage = URL(string: "https://github.com/Parzival-Samanyolu/Desktop-Container/releases")!
    public static let assetName = "Containers.zip"

    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func releases() async throws -> [AppRelease] {
        var request = URLRequest(url: Self.releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Containers-App", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallerError.http(http.statusCode)
        }
        return try JSONDecoder().decode([AppRelease].self, from: data)
    }

    /// The newest release that is newer than `currentVersion` and can be installed, if any.
    public func latestUpdate(currentVersion: String) async throws -> AppRelease? {
        Self.newestUpdate(in: try await releases(), currentVersion: currentVersion)
    }

    public static func newestUpdate(in releases: [AppRelease], currentVersion: String) -> AppRelease? {
        releases
            .filter { !$0.draft && $0.appAsset != nil && $0.expectedSHA256 != nil }
            .filter { InstallerService.isNewer($0.version, than: currentVersion) }
            .max { InstallerService.isNewer($1.version, than: $0.version) }
    }

    /// Downloads the zip to a new temporary folder and checks its SHA-256.
    public func download(_ release: AppRelease) async throws -> URL {
        guard let asset = release.appAsset, let expected = release.expectedSHA256 else {
            throw AppUpdateError.noDownload
        }
        let (temporary, response) = try await session.download(from: asset.browserDownloadURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallerError.http(http.statusCode)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContainersUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(asset.name)
        try FileManager.default.moveItem(at: temporary, to: destination)
        let actual = try Self.sha256(of: destination)
        guard actual == expected else {
            try? FileManager.default.removeItem(at: folder)
            throw AppUpdateError.checksumMismatch
        }
        return destination
    }

    public static func sha256(of file: URL) throws -> String {
        #if canImport(CryptoKit)
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        throw AppUpdateError.checksumUnavailable
        #endif
    }

    /// A shell script that waits for the app to quit, swaps in the new copy, and opens it.
    /// If the copy fails, the old app is put back.
    ///
    /// Arguments: the app's process ID, the new app, the installed app.
    public static let swapScript = """
        #!/bin/sh
        PID="$1"; NEW="$2"; DEST="$3"
        i=0
        while kill -0 "$PID" 2>/dev/null; do
          i=$((i + 1)); [ "$i" -gt 300 ] && exit 1
          sleep 0.1
        done
        BACKUP="$DEST.previous"
        rm -rf "$BACKUP"
        mv "$DEST" "$BACKUP" || { open "$DEST"; exit 1; }
        if /usr/bin/ditto "$NEW" "$DEST"; then
          rm -rf "$BACKUP"
        else
          rm -rf "$DEST"; mv "$BACKUP" "$DEST"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
        /usr/bin/open "$DEST"
        rm -rf "$(dirname "$NEW")"
        """
}

public enum AppUpdateError: Error, LocalizedError, Equatable {
    case noDownload
    case checksumMismatch
    case checksumUnavailable
    case notAnApp
    case wrongApp
    case translocated
    case notWritable(String)

    public var errorDescription: String? {
        switch self {
        case .noDownload:
            "This release has no app to download."
        case .checksumMismatch:
            "The download doesn’t match the checksum published with the release, so it wasn’t installed."
        case .checksumUnavailable:
            "Checksums can’t be checked on this system."
        case .notAnApp:
            "The download doesn’t contain Containers.app."
        case .wrongApp:
            "The download contains a different app, so it wasn’t installed."
        case .translocated:
            "macOS is running Containers from a temporary location. Move Containers to the Applications folder, open it from there, and try again."
        case .notWritable(let folder):
            "Containers can’t replace itself in “\(folder)”. Download the update from GitHub and replace the app yourself."
        }
    }
}

extension AppRelease: Identifiable {
    public var id: String { tagName }
}
