import AppKit
import ContainersKit
import SwiftUI

/// The menu bar window: engine status, running containers and quick actions.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(12)
            Divider()
            if model.isEngineRunning {
                containerList
                Divider()
            }
            VStack(alignment: .leading, spacing: 2) {
                MenuButton("Open Containers", systemImage: "macwindow") { showMainWindow() }
                if model.isEngineRunning {
                    MenuButton("Run Container…", systemImage: "plus") {
                        showMainWindow()
                        model.pendingSheet = .run(image: "")
                    }
                    MenuButton("Stop Engine", systemImage: "stop.circle") { Task { await model.stopEngine() } }
                        .disabled(model.engineTransition != nil)
                } else if case .found = model.cliState {
                    MenuButton("Start Engine", systemImage: "play.circle") { Task { await model.startEngine() } }
                        .disabled(model.engineTransition != nil)
                }
                Divider().padding(.vertical, 4)
                SettingsLink {
                    MenuRowLabel(title: "Settings…", systemImage: "gearshape")
                }
                .buttonStyle(MenuRowButtonStyle())
                MenuButton("Quit Containers", systemImage: "power") { NSApp.terminate(nil) }
            }
            .padding(6)
        }
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "shippingbox.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Containers").font(.headline)
                HStack(spacing: 5) {
                    if model.engineTransition != nil {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle()
                            .fill(model.isEngineRunning ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                    }
                    Text(model.engineTransition ?? (model.isEngineRunning
                        ? String(localized: "Engine running")
                        : String(localized: "Engine stopped")))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var containerList: some View {
        let running = model.runningContainers
        if running.isEmpty {
            Text("No containers running")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(16)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("Running")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                ForEach(running.prefix(10)) { container in
                    ContainerMenuRow(container: container)
                }
                if running.count > 10 {
                    Text("and \(running.count - 10) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func showMainWindow() {
        openWindow(id: WindowID.main)
        NSApp.activate()
    }
}

private struct ContainerMenuRow: View {
    var container: ContainerSummary
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(state: container.state)
            VStack(alignment: .leading, spacing: 0) {
                Text(container.id).lineLimit(1)
                Text(container.image.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if hovering {
                if let url = container.ports.compactMap(\.browserURL).first {
                    Button("Open in Browser", systemImage: "safari") { openURL(url) }
                }
                Button("Restart", systemImage: "arrow.clockwise") {
                    let id = container.id
                    Task { await model.perform(String(localized: "Couldn’t Restart Container")) { try await $0.restart(id) } }
                }
                Button("Stop", systemImage: "stop.fill") {
                    let id = container.id
                    Task { await model.perform(String(localized: "Couldn’t Stop Container")) { try await $0.stop([id]) } }
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
    }
}

private struct MenuButton: View {
    var title: LocalizedStringKey
    var systemImage: String
    var action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            MenuRowLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(MenuRowButtonStyle())
    }
}

private struct MenuRowLabel: View {
    var title: LocalizedStringKey
    var systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// Highlights on hover like a menu item.
private struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRowBody(label: configuration.label)
    }
}

private struct MenuRowBody<Label: View>: View {
    var label: Label
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(isEnabled ? (hovering ? Color.white : Color.primary) : Color.secondary)
            .background(hovering && isEnabled ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
            .onHover { hovering = $0 }
    }
}
