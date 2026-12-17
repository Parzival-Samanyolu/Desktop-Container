import ContainersKit
import SwiftUI

/// Engine status, versions and paths, plus CLI updates.
struct SystemView: View {
    @Environment(AppModel.self) private var model
    @State private var latestRelease: CLIRelease?
    @State private var checkingUpdate = false
    @State private var showInstaller = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "cpu")
                        .font(.system(size: 28))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background((model.isEngineRunning ? Color.green : Color.gray).gradient, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Container Engine").font(.title3.weight(.semibold))
                        Text(statusText).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let transition = model.engineTransition {
                        ProgressView().controlSize(.small)
                        Text(transition).foregroundStyle(.secondary)
                    } else if model.isEngineRunning {
                        Button("Stop") { Task { await model.stopEngine() } }
                    } else {
                        Button("Start") { Task { await model.startEngine() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Containers keep running when you quit this app. Stopping the engine stops every container.")
                    .foregroundStyle(.secondary)
            }

            if let info = model.engineStatus?.info {
                Section("Versions") {
                    DetailRow("Command-line tool", info.client.map { "\($0.version) (\($0.commit ?? "—"))" } ?? "")
                    DetailRow("API server", info.server.map { "\($0.version) (\($0.commit ?? "—"))" } ?? "")
                }
                if let host = info.host {
                    Section("Mac") {
                        DetailRow("System", host.operatingSystem)
                        DetailRow("Architecture", host.architecture)
                        DetailRow("CPUs", "\(host.cpus)")
                    }
                }
                if let paths = info.paths {
                    Section("Locations") {
                        pathRow("Data", paths.appRoot)
                        pathRow("Installation", paths.installRoot)
                        if let logRoot = paths.logRoot { pathRow("Logs", logRoot) }
                    }
                }
            }

            Section("Command-Line Tool") {
                if case .found(let url) = model.cliState {
                    pathRow("Location", url.path)
                }
                HStack {
                    if checkingUpdate {
                        ProgressView().controlSize(.small)
                        Text("Checking for updates…").foregroundStyle(.secondary)
                    } else if let latestRelease {
                        if let current = model.cliVersion, InstallerService.isNewer(latestRelease.version, than: current) {
                            Text("Version \(latestRelease.version) is available.")
                            Spacer()
                            Button("Update…") { showInstaller = true }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Text("The command-line tool is up to date.").foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Check for Updates") { Task { await checkForUpdate() } }
                        .disabled(checkingUpdate)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Engine")
        .sheet(isPresented: $showInstaller) {
            InstallCLISheet()
        }
    }

    private var statusText: String {
        switch model.engineStatus {
        case .running(let info):
            let running = info.resources?.containersRunning ?? model.runningContainers.count
            return String(localized: "Running · \(running) containers running")
        case .stopped, .unregistered:
            return String(localized: "Stopped")
        case nil:
            return String(localized: "Checking…")
        }
    }

    private func pathRow(_ label: LocalizedStringKey, _ path: String) -> some View {
        DetailRow(label: label) {
            HStack {
                Text(path).lineLimit(1).truncationMode(.middle)
                Button("Show in Finder", systemImage: "magnifyingglass.circle") {
                    Finder.reveal(URL(fileURLWithPath: path))
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
    }

    private func checkForUpdate() async {
        checkingUpdate = true
        defer { checkingUpdate = false }
        do {
            latestRelease = try await InstallerService().latestRelease()
        } catch {
            model.show(error, title: String(localized: "Couldn’t Check for Updates"))
        }
    }
}

struct InstallCLISheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Update the Command-Line Tool").font(.title2.weight(.semibold))
            InstallerPanel(onInstalled: { dismiss() })
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
