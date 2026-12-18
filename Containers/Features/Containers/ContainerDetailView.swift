import ContainersKit
import SwiftUI

struct ContainerDetailView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, logs, terminal, files, inspect
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .overview: "Overview"
            case .logs: "Logs"
            case .terminal: "Terminal"
            case .files: "Files"
            case .inspect: "Inspect"
            }
        }
    }

    let containerID: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = DemoMode.tab.flatMap(Tab.init(rawValue:)) ?? .overview
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let container = model.container(containerID) {
                VStack(spacing: 0) {
                    header(container)
                    Divider()
                    switch tab {
                    case .overview:
                        ContainerOverview(container: container)
                    case .logs:
                        LogsView(containerID: containerID)
                    case .terminal:
                        if container.state.isRunning {
                            ContainerTerminalView(containerID: containerID)
                        } else {
                            NotRunningView(
                                systemImage: "terminal",
                                message: "Start the container to open a shell in it.",
                                containerID: containerID)
                        }
                    case .files:
                        if container.state.isRunning {
                            FileBrowserView(source: .container(containerID))
                        } else {
                            NotRunningView(
                                systemImage: "folder",
                                message: "Start the container to browse its files.",
                                containerID: containerID)
                        }
                    case .inspect:
                        InspectView { try await $0.inspectContainer(containerID) }
                            .id(container.state)
                    }
                }
            } else {
                ContentUnavailableView("Container Not Found", systemImage: "shippingbox",
                                       description: Text("“\(containerID)” was deleted."))
            }
        }
        .navigationTitle(containerID)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            if let container = model.container(containerID) {
                ToolbarItemGroup {
                    if container.state.isRunning {
                        Button("Stop", systemImage: "stop.fill") {
                            Task { await model.perform(String(localized: "Couldn’t Stop Container")) { try await $0.stop([containerID]) } }
                        }
                    } else {
                        Button("Start", systemImage: "play.fill") {
                            Task { await model.perform(String(localized: "Couldn’t Start Container")) { try await $0.start(containerID) } }
                        }
                    }
                    Button("Restart", systemImage: "arrow.clockwise") {
                        Task { await model.perform(String(localized: "Couldn’t Restart Container")) { try await $0.restart(containerID) } }
                    }
                    Button("Delete", systemImage: "trash") { confirmDelete = true }
                }
            }
        }
        .confirmationDialog("Delete “\(containerID)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                Task {
                    if await model.perform(String(localized: "Couldn’t Delete Container"), { try await $0.delete([containerID], force: true) }) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("This can’t be undone.")
        }
    }

    private func header(_ container: ContainerSummary) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(container.id)
                    .font(.title2.weight(.semibold))
                HStack(spacing: 6) {
                    StatusDot(state: container.state)
                    Text(container.state.label)
                    Text("·")
                    Text(container.image.displayName)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            PortLinks(ports: container.ports)
        }
        .padding()
    }
}

/// Shown in place of tabs that need a running container, with a way to start it.
private struct NotRunningView: View {
    var systemImage: String
    var message: LocalizedStringKey
    var containerID: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Container Not Running", systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            Button("Start Container") {
                Task { await model.perform(String(localized: "Couldn’t Start Container")) { try await $0.start(containerID) } }
            }
            .disabled(!model.isEngineRunning)
        }
    }
}

struct ContainerOverview: View {
    var container: ContainerSummary

    var body: some View {
        Form {
            Section("General") {
                DetailRow("Name", container.id)
                DetailRow("Image", container.imageReference)
                DetailRow("Image Digest", container.imageDigest)
                DetailRow("Platform", "\(container.os)/\(container.architecture)")
                DetailRow(label: "Created") {
                    if let date = container.creationDate {
                        Text(date, format: .dateTime)
                    } else {
                        Text("—")
                    }
                }
                DetailRow(label: "Started") {
                    if let date = container.startedDate, container.state.isRunning {
                        Text(date, format: .dateTime)
                    } else {
                        Text("—")
                    }
                }
                DetailRow("Command", container.command.joined(separator: " "))
                DetailRow("Working Directory", container.workingDirectory)
            }
            Section("Resources") {
                DetailRow("CPUs", "\(container.cpus)")
                DetailRow("Memory", Formatting.memory(container.memoryBytes))
            }
            Section("Network") {
                if container.networks.isEmpty {
                    Text("Not connected").foregroundStyle(.secondary)
                }
                ForEach(container.networks, id: \.self) { network in
                    DetailRow(label: LocalizedStringKey(network.network)) {
                        Text("\(network.ipv4Address)  ·  gateway \(network.ipv4Gateway)")
                            .monospacedDigit()
                    }
                }
                if !container.ports.isEmpty {
                    DetailRow(label: "Ports") { PortLinks(ports: container.ports) }
                }
            }
            if !container.mounts.isEmpty {
                Section("Mounts") {
                    ForEach(container.mounts, id: \.self) { mount in
                        DetailRow(label: LocalizedStringKey(mount.destination)) {
                            HStack {
                                Text(mount.source)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Tag(mount.kind.rawValue)
                                if mount.readOnly { Tag("read-only") }
                            }
                        }
                    }
                }
            }
            if !container.environment.isEmpty {
                Section("Environment") {
                    ForEach(container.environment, id: \.self) { variable in
                        let parts = variable.split(separator: "=", maxSplits: 1).map(String.init)
                        DetailRow(parts.first ?? "", parts.count > 1 ? parts[1] : "")
                    }
                }
            }
            if !container.labels.isEmpty {
                Section("Labels") {
                    ForEach(container.labels.sorted(by: { $0.key < $1.key }), id: \.key) { label in
                        DetailRow(LocalizedStringKey(label.key), label.value)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension DetailRow where Value == Text {
    init(_ label: String, _ text: String) {
        self.init(LocalizedStringKey(stringLiteral: label), text)
    }
}
