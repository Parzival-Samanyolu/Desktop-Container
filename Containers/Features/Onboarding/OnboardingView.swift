import AppKit
import ContainersKit
import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.onboardingComplete) private var onboardingComplete = false

    private var isInstalled: Bool {
        if case .found = model.cliState { return true }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                    Text("Welcome to Containers")
                        .font(.largeTitle.weight(.semibold))
                    Text("Run Linux containers on your Mac with Apple’s container tool.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    StepRow(number: 1, title: "Install the command-line tool", isDone: isInstalled, isCurrent: !isInstalled) {
                        if !isInstalled {
                            InstallerPanel(onInstalled: {})
                        } else if case .found(let url) = model.cliState {
                            Text("Installed at \(url.path)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider().padding(.leading, 52)
                    StepRow(number: 2, title: "Start the engine", isDone: model.isEngineRunning, isCurrent: isInstalled && !model.isEngineRunning) {
                        if isInstalled && !model.isEngineRunning {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("The first start downloads a small Linux kernel, which takes a minute.")
                                    .foregroundStyle(.secondary)
                                if let transition = model.engineTransition {
                                    HStack {
                                        ProgressView().controlSize(.small)
                                        Text(transition).foregroundStyle(.secondary)
                                    }
                                } else {
                                    Button("Start Engine") { Task { await model.startEngine() } }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                    Divider().padding(.leading, 52)
                    StepRow(number: 3, title: "Run your first container", isDone: false, isCurrent: model.isEngineRunning) {
                        if model.isEngineRunning {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Try a web server: run nginx and open it on port 8080.")
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("Get Started") { onboardingComplete = true }
                                        .buttonStyle(.borderedProminent)
                                    Button("Run nginx") {
                                        onboardingComplete = true
                                        model.pendingSheet = .run(image: "docker.io/library/nginx:latest")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: 560)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .background(.windowBackground)
    }
}

private struct StepRow<Content: View>: View {
    var number: Int
    var title: LocalizedStringKey
    var isDone: Bool
    var isCurrent: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(isDone ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(isCurrent ? Color.accentColor.gradient : Color.secondary.opacity(0.25).gradient))
                if isDone {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.callout.weight(.semibold)).foregroundStyle(isCurrent ? Color.white : Color.secondary)
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(isDone || isCurrent ? .primary : .secondary)
                content
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }
}

/// Downloads Apple's signed installer and opens it, or lets the user point at an existing tool.
@MainActor
@Observable
final class InstallerModel {
    enum Phase: Equatable {
        case idle
        case fetching
        case downloading(version: String)
        case verifying
        case installing
        case failed(String)
    }

    var phase: Phase = .idle

    var isBusy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    func install(model: AppModel) async {
        let service = InstallerService()
        do {
            phase = .fetching
            let release = try await service.latestRelease()
            guard let asset = release.installerAsset else { throw InstallerError.noInstallerAsset }
            phase = .downloading(version: release.version)
            let package = try await service.download(asset)
            phase = .verifying
            try await service.verifySignature(of: package)
            phase = .installing
            try await service.openInstaller(package)
            try await waitForInstallerToFinish()
            model.locateCLI()
            await model.refresh()
            if case .found = model.cliState {
                phase = .idle
            } else {
                phase = .failed(String(localized: "The installation didn’t finish. You can try again."))
            }
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Waits until macOS Installer has opened and then quit.
    private func waitForInstallerToFinish() async throws {
        let bundleID = "com.apple.installer"
        func isRunning() -> Bool {
            NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
        }
        var sawInstaller = false
        for _ in 0..<1800 {
            try await Task.sleep(for: .seconds(1))
            if isRunning() {
                sawInstaller = true
            } else if sawInstaller {
                return
            }
        }
    }
}

struct InstallerPanel: View {
    var onInstalled: () -> Void
    @Environment(AppModel.self) private var model
    @State private var installer = InstallerModel()
    @State private var choosingExisting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch installer.phase {
            case .idle, .failed:
                Text("Containers downloads Apple’s signed installer from GitHub and opens it. Installer asks for your password.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .failed(let message) = installer.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Download and Install") {
                        Task {
                            await installer.install(model: model)
                            if case .found = model.cliState, installer.phase == .idle { onInstalled() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Choose Existing Tool…") { choosingExisting = true }
                    Link("Download Manually", destination: InstallerService.releasesPage)
                        .padding(.leading, 4)
                }
            case .fetching:
                progress("Finding the latest release…")
            case .downloading(let version):
                progress("Downloading container \(version)…")
            case .verifying:
                progress("Checking Apple’s signature…")
            case .installing:
                progress("Finish the steps in Installer.")
            }
        }
        .fileImporter(isPresented: $choosingExisting, allowedContentTypes: [.unixExecutable, .item]) { result in
            if case .success(let url) = result {
                UserDefaults.standard.set(url.path, forKey: Preferences.cliPath)
                model.locateCLI()
                model.refreshSoon()
            }
        }
    }

    private func progress(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }
}
