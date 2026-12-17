import AppKit
import ContainersKit
import Foundation
import Observation

/// An error to show in an alert.
struct AppError: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
}

/// Something the main window should present, requested from menus or other windows.
enum PendingSheet: Identifiable, Equatable {
    case run(image: String)
    case pull

    var id: String {
        switch self {
        case .run(let image): "run-\(image)"
        case .pull: "pull"
        }
    }
}

/// App-wide state: where the CLI is, whether the engine runs, and the current resources.
///
/// It polls the CLI because `container` has no event stream: every 2 seconds while the main
/// window is open, every 10 seconds when only the menu bar is in use.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum CLIState: Equatable {
        case checking
        case missing
        case found(URL)
    }

    private(set) var cliState: CLIState = .checking
    /// `nil` until the first status check finishes.
    private(set) var engineStatus: EngineStatus?
    private(set) var containers: [ContainerSummary] = []
    private(set) var images: [ImageSummary] = []
    private(set) var volumes: [VolumeSummary] = []
    private(set) var networks: [NetworkSummary] = []
    private(set) var diskUsage: DiskUsage?
    private(set) var lastRefresh: Date?

    /// Set while the engine is starting or stopping.
    private(set) var engineTransition: String?
    var lastError: AppError?
    var pendingSheet: PendingSheet?
    var mainWindowVisible = false {
        didSet { if mainWindowVisible && !oldValue { refreshSoon() } }
    }

    /// Set by the menu bar label; opens the main window from outside SwiftUI views.
    @ObservationIgnored var openMainWindowAction: (() -> Void)?

    private(set) var engine: ContainerEngine?
    private(set) var files: FileService?
    private var pollTask: Task<Void, Never>?
    private var isRefreshing = false
    /// Set when a refresh is asked for while one is running, so it runs again afterwards
    /// instead of being dropped.
    private var refreshRequested = false
    private var bootstrapped = false

    var isEngineRunning: Bool { engineStatus?.isRunning == true }
    var runningContainers: [ContainerSummary] { containers.filter { $0.state.isRunning } }
    var cliVersion: String? { engineStatus?.info?.client?.version }

    // MARK: Lifecycle

    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        locateCLI()
        Task {
            await refresh()
            if UserDefaults.standard.bool(forKey: Preferences.startEngineOnLaunch),
               cliState != .missing, engineStatus?.isRunning == false {
                await startEngine()
            }
        }
        startPolling()
    }

    func locateCLI() {
        if DemoMode.isEnabled {
            if DemoMode.cliMissing {
                cliState = .missing
                return
            }
            let url = URL(fileURLWithPath: "/usr/local/bin/container")
            let cli = ContainerCLI(executableURL: url, runner: DemoRunner())
            engine = ContainerEngine(cli: cli)
            files = FileService(cli: cli)
            cliState = .found(url)
            return
        }
        let custom = UserDefaults.standard.string(forKey: Preferences.cliPath)
        if let url = ContainerCLI.locate(customPath: custom) {
            if case .found(let current) = cliState, current == url { return }
            let cli = ContainerCLI(executableURL: url)
            engine = ContainerEngine(cli: cli)
            files = FileService(cli: cli)
            cliState = .found(url)
        } else {
            engine = nil
            files = nil
            cliState = .missing
            engineStatus = nil
            clearResources()
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval: Duration = (self?.mainWindowVisible ?? false) ? .seconds(2) : .seconds(10)
                try? await Task.sleep(for: interval)
                guard let self else { return }
                await self.refresh()
            }
        }
    }

    func refreshSoon() {
        Task { await refresh() }
    }

    // MARK: Refresh

    func refresh() async {
        if isRefreshing {
            refreshRequested = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshRequested = false
            await refreshOnce()
        } while refreshRequested
    }

    private func refreshOnce() async {
        if cliState == .missing && !DemoMode.isEnabled { locateCLI() }
        guard let engine else { return }

        let status: EngineStatus
        do {
            status = try await engine.status()
        } catch {
            // The binary disappeared (uninstalled) or can't launch.
            locateCLI()
            return
        }
        engineStatus = status
        guard status.isRunning else {
            clearResources()
            return
        }

        async let containers = try? engine.containers()
        async let images = try? engine.images()
        async let volumes = try? engine.volumes()
        async let networks = try? engine.networks()
        let results = await (containers, images, volumes, networks)
        if let value = results.0 { self.containers = value }
        if let value = results.1 { self.images = value }
        if let value = results.2 { self.volumes = value }
        if let value = results.3 { self.networks = value }
        lastRefresh = Date()
    }

    func refreshDiskUsage() async {
        guard let engine, isEngineRunning else { return }
        diskUsage = try? await engine.diskUsage()
    }

    private func clearResources() {
        containers = []
        images = []
        volumes = []
        networks = []
        diskUsage = nil
    }

    // MARK: Actions

    /// Runs an engine action, shows any error in an alert, then refreshes.
    /// Returns whether the action succeeded.
    @discardableResult
    func perform(
        _ failureTitle: String,
        _ action: @escaping @Sendable (ContainerEngine) async throws -> Void
    ) async -> Bool {
        guard let engine else {
            lastError = AppError(title: failureTitle, message: CLIError.notInstalled.localizedDescription)
            return false
        }
        let succeeded: Bool
        do {
            try await action(engine)
            succeeded = true
        } catch is CancellationError {
            succeeded = false
        } catch {
            show(error, title: failureTitle)
            succeeded = false
        }
        // Show the result right away rather than at the next poll.
        await refresh()
        return succeeded
    }

    func show(_ error: Error, title: String) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        lastError = AppError(title: title, message: message)
    }

    func startEngine() async {
        guard engineTransition == nil else { return }
        engineTransition = String(localized: "Starting engine…")
        defer { engineTransition = nil }
        await perform(String(localized: "Couldn’t Start the Engine")) { try await $0.startEngine(installKernel: true) }
        await refresh()
    }

    func stopEngine() async {
        guard engineTransition == nil else { return }
        engineTransition = String(localized: "Stopping engine…")
        defer { engineTransition = nil }
        await perform(String(localized: "Couldn’t Stop the Engine")) { try await $0.stopEngine() }
        await refresh()
    }

    func showMainWindowIfNeeded() {
        let hasMainWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        if !hasMainWindow { openMainWindowAction?() }
        NSApp.activate()
    }

    // MARK: Lookups

    func container(_ id: String) -> ContainerSummary? {
        containers.first { $0.id == id }
    }

    func containers(using image: ImageSummary) -> [ContainerSummary] {
        containers.filter { $0.imageReference == image.reference || $0.imageDigest == image.digest }
    }

    func containers(usingVolume name: String) -> [ContainerSummary] {
        containers.filter { $0.volumeNames.contains(name) }
    }

    func containers(onNetwork name: String) -> [ContainerSummary] {
        containers.filter { $0.networks.contains { $0.network == name } }
    }
}
