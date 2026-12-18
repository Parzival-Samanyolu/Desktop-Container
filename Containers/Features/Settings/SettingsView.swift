import ContainersKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Engine", systemImage: "cpu") { EngineSettings() }
            Tab("Updates", systemImage: "arrow.down.circle") { UpdateSettings() }
        }
        .frame(width: 500)
        .scenePadding()
    }
}

private struct GeneralSettings: View {
    @AppStorage(Preferences.startEngineOnLaunch) private var startEngineOnLaunch = false
    @AppStorage(Preferences.showMenuBarIcon) private var showMenuBarIcon = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?

    var body: some View {
        Form {
            Toggle("Open at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
            if let loginItemError {
                Text(loginItemError).font(.callout).foregroundStyle(.red)
            }
            Toggle("Start the engine when Containers opens", isOn: $startEngineOnLaunch)
            Toggle("Show in menu bar", isOn: $showMenuBarIcon)
            Text("Containers keep running after you quit the app. Stop them, or stop the engine, to free up memory.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct UpdateSettings: View {
    @AppStorage(Preferences.checkForUpdates) private var checkForUpdates = true
    private let updater = Updater.shared

    var body: some View {
        Form {
            Section {
                Toggle("Check for updates automatically", isOn: $checkForUpdates)
                LabeledContent("Version", value: updater.currentVersion)
                LabeledContent("Last checked") {
                    if let date = updater.lastChecked {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                if let available = updater.available {
                    LabeledContent("Available", value: available.version)
                }
                LabeledContent {
                    HStack {
                        if updater.phase == .checking {
                            ProgressView().controlSize(.small)
                        }
                        Button("Check Now") {
                            Task { await updater.check(userInitiated: true) }
                        }
                        .disabled(updater.isBusy)
                    }
                } label: {
                    if let error = updater.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Updates come from the Containers releases on GitHub. Each download is checked against the SHA-256 published with its release before it’s installed.")
                    Link("Releases on GitHub", destination: AppUpdateService.releasesPage)
                }
                .foregroundStyle(.secondary)
                .font(.callout)
            }
        }
        .formStyle(.grouped)
    }
}

private struct EngineSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.cliPath) private var cliPath = ""
    @State private var choosing = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Command-line tool") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(resolvedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        HStack {
                            if !cliPath.isEmpty {
                                Button("Use Default") {
                                    cliPath = ""
                                    model.locateCLI()
                                    model.refreshSoon()
                                }
                            }
                            Button("Choose…") { choosing = true }
                        }
                    }
                }
                if let version = model.cliVersion {
                    LabeledContent("Version", value: version)
                }
            } footer: {
                Text("Containers looks in /usr/local/bin first. Choose a different copy if you built the tool yourself.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Engine") {
                    if model.isEngineRunning {
                        Button("Stop Engine") { Task { await model.stopEngine() } }
                    } else {
                        Button("Start Engine") { Task { await model.startEngine() } }
                    }
                }
                .disabled(model.engineTransition != nil || model.engine == nil)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.unixExecutable, .item]) { result in
            if case .success(let url) = result {
                cliPath = url.path
                model.locateCLI()
                model.refreshSoon()
            }
        }
    }

    private var resolvedPath: String {
        if case .found(let url) = model.cliState { return url.path }
        return String(localized: "Not found")
    }
}
