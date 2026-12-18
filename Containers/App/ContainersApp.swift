import AppKit
import ContainersKit
import SwiftUI

@main
struct ContainersApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Preferences.showMenuBarIcon) private var showMenuBarIcon = true
    private let model = AppModel.shared

    var body: some Scene {
        Window("Containers", id: WindowID.main) {
            MainWindow()
                .environment(model)
        }
        .defaultSize(width: 1120, height: 720)
        .defaultLaunchBehavior(.presented)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }

        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// The menu bar icon. It renders at launch, so it also hands SwiftUI's window-opening
/// action to the app model for use outside views.
private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.isEngineRunning ? "shippingbox.fill" : "shippingbox")
            .accessibilityLabel("Containers")
            .onAppear {
                model.openMainWindowAction = { openWindow(id: WindowID.main) }
            }
    }
}

enum WindowID {
    static let main = "main"
}

enum Preferences {
    static let cliPath = "cliPath"
    static let startEngineOnLaunch = "startEngineOnLaunch"
    static let showMenuBarIcon = "showMenuBarIcon"
    static let onboardingComplete = "onboardingComplete"
    static let showStoppedContainers = "showStoppedContainers"
    static let checkForUpdates = "checkForUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"
    static let skippedVersion = "skippedVersion"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.bootstrap()
            DemoMode.scheduleSnapshotIfRequested()
            Updater.shared.start()
        }
        // SwiftUI doesn't always present the main window at launch when the app also has a
        // menu bar extra. Open it if nothing is showing.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            AppModel.shared.showMainWindowIfNeeded()
        }
    }

    /// Clicking the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainActor.assumeIsolated { AppModel.shared.showMainWindowIfNeeded() }
        }
        return true
    }

    /// Closing the window leaves the app running in the menu bar. Containers keep running
    /// either way: they belong to the engine, not to this app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                Task { await Updater.shared.check(userInitiated: true) }
            }
        }
        CommandGroup(after: .newItem) {
            Button("Run Container…") { model.pendingSheet = .run(image: "") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!model.isEngineRunning)
            Button("Pull Image…") { model.pendingSheet = .pull }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!model.isEngineRunning)
        }
        CommandGroup(after: .toolbar) {
            Button("Refresh") { model.refreshSoon() }
                .keyboardShortcut("r", modifiers: [.command])
        }
        CommandMenu("Engine") {
            Button("Start Engine") { Task { await model.startEngine() } }
                .disabled(model.isEngineRunning || model.engineTransition != nil)
            Button("Stop Engine") { Task { await model.stopEngine() } }
                .disabled(!model.isEngineRunning || model.engineTransition != nil)
        }
    }
}
