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
            Image(systemName: model.isEngineRunning ? "shippingbox.fill" : "shippingbox")
                .accessibilityLabel("Containers")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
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
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.bootstrap()
            DemoMode.scheduleSnapshotIfRequested()
        }
    }

    /// Clicking the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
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
