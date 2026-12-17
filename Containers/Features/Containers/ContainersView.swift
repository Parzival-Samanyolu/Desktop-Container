import ContainersKit
import SwiftUI

struct ContainersView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.showStoppedContainers) private var showStopped = true
    @State private var selection = Set<ContainerSummary.ID>()
    @State private var sortOrder = [KeyPathComparator(\ContainerSummary.state), KeyPathComparator(\ContainerSummary.id)]
    @State private var search = ""
    @State private var path: [String] = []
    @State private var pendingDelete: [String] = []

    private var rows: [ContainerSummary] {
        model.containers
            .filter { showStopped || $0.state.isRunning }
            .filter {
                search.isEmpty
                    || $0.id.localizedCaseInsensitiveContains(search)
                    || $0.imageReference.localizedCaseInsensitiveContains(search)
            }
            .sorted(using: sortOrder)
    }

    private var selected: [ContainerSummary] {
        model.containers.filter { selection.contains($0.id) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ResourceContainer(isEmpty: rows.isEmpty) {
                table
            } empty: {
                emptyState
            }
            .navigationTitle("Containers")
            .navigationSubtitle(subtitle)
            .searchable(text: $search, placement: .toolbar, prompt: "Search containers")
            .toolbar { toolbar }
            .navigationDestination(for: String.self) { id in
                ContainerDetailView(containerID: id)
            }
            .confirmationDialog(
                deleteTitle,
                isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
            ) {
                Button("Delete", role: .destructive) { delete(pendingDelete) }
            } message: {
                Text("Running containers are stopped first. This can’t be undone.")
            }
        }
        .onAppear {
            if DemoMode.isEnabled, let id = DemoMode.openContainer, path.isEmpty, DemoMode.section == "containers" {
                path = [id]
            }
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.id) { container in
                HStack(spacing: 8) {
                    StatusDot(state: container.state)
                    Text(container.id)
                        .fontWeight(.medium)
                }
            }
            .width(min: 140, ideal: 200)
            TableColumn("Image", value: \.imageReference) { container in
                Text(container.image.displayName)
                    .foregroundStyle(.secondary)
                    .help(container.imageReference)
            }
            .width(min: 120, ideal: 200)
            TableColumn("Status", value: \.state) { container in
                if container.state.isRunning, let started = container.startedDate {
                    Text(Self.uptime(since: started))
                } else {
                    Text(container.state.label)
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 90, ideal: 120)
            TableColumn("Ports") { container in
                PortLinks(ports: container.ports)
            }
            .width(min: 110, ideal: 150)
            TableColumn("IP Address") { container in
                Text(container.ipAddresses.joined(separator: ", "))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 110)
            TableColumn("CPUs", value: \.cpus) { container in
                Text(container.cpus, format: .number)
                    .monospacedDigit()
            }
            .width(50)
            TableColumn("Memory", value: \.memorySortKey) { container in
                Text(Formatting.memory(container.memoryBytes))
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 80)
        }
        .contextMenu(forSelectionType: ContainerSummary.ID.self) { ids in
            ContainerActionsMenu(ids: Array(ids), onDelete: { pendingDelete = $0 }, onOpen: { path.append($0) })
        } primaryAction: { ids in
            if let id = ids.first { path.append(id) }
        }
        .onDeleteCommand { pendingDelete = Array(selection) }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            ContentUnavailableView {
                Label("No Containers", systemImage: "shippingbox")
            } description: {
                Text(showStopped ? "Run a container from an image to get started." : "No containers are running.")
            } actions: {
                Button("Run a Container…") { model.pendingSheet = .run(image: "") }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Run", systemImage: "plus") { model.pendingSheet = .run(image: "") }
                .help("Run a new container")
                .disabled(!model.isEngineRunning)
        }
        ToolbarItemGroup {
            Button("Start", systemImage: "play.fill") {
                let ids = selected.filter { !$0.state.isRunning }.map(\.id)
                Task {
                    await model.perform(String(localized: "Couldn’t Start Container")) { engine in
                        for id in ids { try await engine.start(id) }
                    }
                }
            }
            .help("Start")
            .disabled(!selected.contains { !$0.state.isRunning })

            Button("Stop", systemImage: "stop.fill") {
                let ids = selected.filter(\.state.isRunning).map(\.id)
                Task { await model.perform(String(localized: "Couldn’t Stop Container")) { try await $0.stop(ids) } }
            }
            .help("Stop")
            .disabled(!selected.contains { $0.state.isRunning })

            Button("Restart", systemImage: "arrow.clockwise") {
                let ids = selected.map(\.id)
                Task {
                    await model.perform(String(localized: "Couldn’t Restart Container")) { engine in
                        for id in ids { try await engine.restart(id) }
                    }
                }
            }
            .help("Restart")
            .disabled(selected.isEmpty)

            Button("Delete", systemImage: "trash") { pendingDelete = Array(selection) }
                .help("Delete")
                .disabled(selection.isEmpty)
        }
        ToolbarItem {
            Toggle("Show Stopped", systemImage: "eye", isOn: $showStopped)
                .help(showStopped ? "Hide stopped containers" : "Show stopped containers")
        }
    }

    /// `Up 3 hours`, rounded to the largest unit, like `docker ps`.
    static func uptime(since date: Date, now: Date = Date()) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        switch minutes {
        case ..<1: return String(localized: "Up less than a minute")
        case ..<60: return String(localized: "Up \(minutes) min")
        case ..<(60 * 24): return String(localized: "Up \(minutes / 60) hr")
        default: return String(localized: "Up \(minutes / (60 * 24)) days")
        }
    }

    private var subtitle: String {
        let running = model.runningContainers.count
        return String(localized: "\(running) running, \(model.containers.count) total")
    }

    private var deleteTitle: String {
        pendingDelete.count == 1
            ? String(localized: "Delete “\(pendingDelete[0])”?")
            : String(localized: "Delete \(pendingDelete.count) containers?")
    }

    private func delete(_ ids: [String]) {
        selection.subtract(ids)
        Task { await model.perform(String(localized: "Couldn’t Delete Container")) { try await $0.delete(ids, force: true) } }
    }
}

/// Context menu actions shared by the table and the detail view.
struct ContainerActionsMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var ids: [String]
    var onDelete: ([String]) -> Void
    var onOpen: ((String) -> Void)?

    private var containers: [ContainerSummary] { ids.compactMap { model.container($0) } }

    var body: some View {
        if ids.count == 1, let onOpen, let id = ids.first {
            Button("Open") { onOpen(id) }
            Divider()
        }
        if containers.contains(where: { !$0.state.isRunning }) {
            Button("Start") {
                let ids = containers.filter { !$0.state.isRunning }.map(\.id)
                Task {
                    await model.perform(String(localized: "Couldn’t Start Container")) { engine in
                        for id in ids { try await engine.start(id) }
                    }
                }
            }
        }
        if containers.contains(where: \.state.isRunning) {
            Button("Stop") {
                let ids = containers.filter(\.state.isRunning).map(\.id)
                Task { await model.perform(String(localized: "Couldn’t Stop Container")) { try await $0.stop(ids) } }
            }
            Button("Kill") {
                let ids = containers.filter(\.state.isRunning).map(\.id)
                Task { await model.perform(String(localized: "Couldn’t Kill Container")) { try await $0.kill(ids) } }
            }
        }
        Button("Restart") {
            let ids = self.ids
            Task {
                await model.perform(String(localized: "Couldn’t Restart Container")) { engine in
                    for id in ids { try await engine.restart(id) }
                }
            }
        }
        if ids.count == 1, let container = containers.first {
            let links = container.ports.compactMap(\.browserURL)
            if !links.isEmpty {
                Divider()
                ForEach(links, id: \.self) { url in
                    Button("Open \(url.absoluteString)") { openURL(url) }
                }
            }
            Divider()
            Button("Copy ID") { copy(container.id) }
            Button("Run Another from This Image…") { model.pendingSheet = .run(image: container.imageReference) }
        }
        Divider()
        Button("Delete…", role: .destructive) { onDelete(ids) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Published ports as links that open in the browser.
struct PortLinks: View {
    var ports: [PortMapping]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ports, id: \.self) { port in
                if let url = port.browserURL {
                    Link(port.displayString, destination: url)
                        .fixedSize()
                        .help(url.absoluteString)
                } else {
                    Text(port.displayString)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .lineLimit(1)
        .monospacedDigit()
    }
}
