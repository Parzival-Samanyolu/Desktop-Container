import Foundation
import Testing
@testable import ContainersKit

@Suite struct AppUpdateTests {
    private func releases() throws -> [AppRelease] {
        try JSONDecoder().decode([AppRelease].self, from: fixture("app-releases.json"))
    }

    @Test func decodesReleases() throws {
        let all = try releases()
        #expect(all.count == 5)
        let release = all[1]
        #expect(release.version == "0.2.0")
        #expect(release.prerelease)
        #expect(release.publishedAt != nil)
        #expect(release.appAsset?.size == 1_700_000)
        #expect(release.expectedSHA256 == String(repeating: "a", count: 64))
        #expect(release.notes == "## What's new\n\n- Terminal tab")
    }

    @Test func picksNewestInstallableRelease() throws {
        let update = AppUpdateService.newestUpdate(in: try releases(), currentVersion: "0.1.1")
        // The draft (0.3.0) and the release without a checksum (0.1.10) are skipped.
        #expect(update?.version == "0.2.0")
    }

    @Test func noUpdateWhenCurrent() throws {
        #expect(AppUpdateService.newestUpdate(in: try releases(), currentVersion: "0.2.0") == nil)
        #expect(AppUpdateService.newestUpdate(in: try releases(), currentVersion: "1.0") == nil)
    }

    @Test func readsChecksumFromReleaseWorkflowNotes() {
        let hash = String(repeating: "0123456789abcdef", count: 4)
        #expect(AppRelease.sha256(in: "Notes\n\nSHA-256 of Containers.zip: `\(hash)`\n") == hash)
        #expect(AppRelease.sha256(in: "SHA-256 of Other.zip: `\(hash)`") == nil)
        #expect(AppRelease.sha256(in: "SHA-256 of Containers.zip: `abc`") == nil)
    }

    @Test func swapScriptIsValidShell() throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID()).sh")
        try AppUpdateService.swapScript.write(to: script, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: script) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-n", script.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func terminalCommand() {
        let arguments = TerminalCommand.arguments(containerID: "web")
        #expect(Array(arguments.prefix(5)) == ["exec", "--interactive", "--tty", "--env", "TERM=xterm-256color"])
        #expect(arguments.suffix(4) == ["web", "sh", "-c", TerminalCommand.shellScript])
        #expect(TerminalCommand.arguments(containerID: "web", user: "root").contains("--user"))
    }
}
