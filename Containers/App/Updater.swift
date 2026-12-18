import AppKit
import ContainersKit
import Observation
import SwiftUI

/// Checks this app's GitHub releases for a newer version, then downloads it, checks its
/// SHA-256, swaps it in place of the running copy, and relaunches.
///
/// Containers keep running throughout: they belong to the engine, not to this app.
@Observable @MainActor
final class Updater {
    static let shared = Updater()

    enum Phase: Equatable {
        case idle
        case checking
        case downloading
        case installing
    }

    private(set) var phase: Phase = .idle
    private(set) var available: AppRelease?
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: Preferences.lastUpdateCheck) as? Date
    private(set) var lastError: String?

    @ObservationIgnored private let service = AppUpdateService()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var window: NSWindow?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isBusy: Bool { phase != .idle }

    private var automaticChecks: Bool {
        UserDefaults.standard.object(forKey: Preferences.checkForUpdates) as? Bool ?? true
    }

    /// Checks shortly after launch, then once a day.
    func start() {
        guard !DemoMode.isEnabled, loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                guard let self else { return }
                if self.automaticChecks { await self.check(userInitiated: false) }
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    /// Looks for a newer release. When the user asked, it always answers; automatic checks
    /// stay quiet unless there's an update the user hasn't skipped.
    func check(userInitiated: Bool) async {
        guard phase == .idle else {
            if userInitiated, let available { present(available) }
            return
        }
        phase = .checking
        defer { if phase == .checking { phase = .idle } }
        do {
            let update = try await service.latestUpdate(currentVersion: currentVersion)
            lastChecked = .now
            UserDefaults.standard.set(lastChecked, forKey: Preferences.lastUpdateCheck)
            lastError = nil
            available = update
            if let update {
                let skipped = UserDefaults.standard.string(forKey: Preferences.skippedVersion)
                if userInitiated || skipped != update.version {
                    present(update)
                }
            } else if userInitiated {
                alert(
                    title: String(localized: "You’re up to date"),
                    message: String(localized: "Containers \(currentVersion) is the newest version."))
            }
        } catch {
            lastError = error.localizedDescription
            if userInitiated {
                alert(title: String(localized: "Couldn’t Check for Updates"), message: error.localizedDescription)
            }
        }
    }

    func skip(_ release: AppRelease) {
        UserDefaults.standard.set(release.version, forKey: Preferences.skippedVersion)
        closeWindow()
    }

    func closeWindow() {
        window?.close()
        window = nil
    }

    /// Downloads, verifies and installs the release, then relaunches.
    func install(_ release: AppRelease) async {
        guard phase == .idle else { return }
        phase = .downloading
        do {
            let installed = Bundle.main.bundleURL
            try Self.checkCanReplace(installed)
            let zip = try await service.download(release)
            phase = .installing
            let folder = zip.deletingLastPathComponent()
            let unzip = try await ProcessRunner().run(
                URL(fileURLWithPath: "/usr/bin/ditto"),
                arguments: ["-x", "-k", zip.path, folder.path], stdin: nil)
            guard unzip.exitCode == 0 else { throw AppUpdateError.notAnApp }
            let newApp = folder.appendingPathComponent("Containers.app")
            guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")) else {
                throw AppUpdateError.notAnApp
            }
            guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
                throw AppUpdateError.wrongApp
            }
            let script = folder.appendingPathComponent("install.sh")
            try AppUpdateService.swapScript.write(to: script, atomically: true, encoding: .utf8)

            // Detach the installer so it outlives this process, which it waits for.
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = [
                "-c", "nohup /bin/sh \"$0\" \"$1\" \"$2\" \"$3\" >/dev/null 2>&1 &",
                script.path, String(ProcessInfo.processInfo.processIdentifier), newApp.path, installed.path,
            ]
            try launcher.run()
            launcher.waitUntilExit()
            NSApp.terminate(nil)
        } catch {
            phase = .idle
            alert(title: String(localized: "Couldn’t Install the Update"), message: error.localizedDescription)
        }
    }

    private static func checkCanReplace(_ app: URL) throws {
        if app.path.contains("/AppTranslocation/") { throw AppUpdateError.translocated }
        let parent = app.deletingLastPathComponent()
        let files = FileManager.default
        guard files.isWritableFile(atPath: parent.path), files.isWritableFile(atPath: app.path) else {
            throw AppUpdateError.notWritable(parent.path)
        }
    }

    // MARK: Windows

    private func present(_ release: AppRelease) {
        if let window {
            window.contentViewController = NSHostingController(rootView: UpdateView(release: release))
            window.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(contentViewController: NSHostingController(rootView: UpdateView(release: release)))
            window.title = String(localized: "Software Update")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            window.makeKeyAndOrderFront(nil)
            self.window = window
        }
        NSApp.activate()
    }

    private func alert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}

/// The “new version available” window.
private struct UpdateView: View {
    let release: AppRelease
    private let updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("A new version of Containers is available")
                        .font(.title3.weight(.semibold))
                    Text("Containers \(release.version) is available. You have \(updater.currentVersion).")
                        .foregroundStyle(.secondary)
                }
            }

            if !release.notes.isEmpty {
                ScrollView {
                    Text(Self.render(release.notes))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 180)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }

            Text("Containers will quit, update and reopen. Your containers keep running.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Button("Skip This Version") { updater.skip(release) }
                    .disabled(updater.isBusy)
                Spacer()
                if updater.phase == .downloading || updater.phase == .installing {
                    ProgressView().controlSize(.small)
                    Text(updater.phase == .downloading ? "Downloading…" : "Installing…")
                        .foregroundStyle(.secondary)
                }
                Button("Later") { updater.closeWindow() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(updater.isBusy)
                Button("Install and Relaunch") {
                    Task { await updater.install(release) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(updater.isBusy)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    /// Release notes are Markdown. Headings become bold lines; inline styles and links are kept.
    static func render(_ markdown: String) -> AttributedString {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let trimmed = line.drop { $0 == "#" }
            if trimmed.count != line.count {
                return "**\(trimmed.trimmingCharacters(in: .whitespaces))**"
            }
            return String(line)
        }
        let text = lines.joined(separator: "\n")
        return (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
