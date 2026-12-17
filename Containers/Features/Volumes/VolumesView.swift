import ContainersKit
import SwiftUI

struct VolumesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<VolumeSummary.ID>()
    @State private var sortOrder = [KeyPathComparator(\VolumeSummary.name)]
    @State private var search = ""
    @State private var path: [String] = []
    @State private var showCreate = false
    @State private var pendingDelete: [String] = []

    private var rows: [VolumeSummary] {
        model.volumes
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ResourceContainer(isEmpty: rows.isEmpty) {
                table
            } empty: {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label("No Volumes", systemImage: "externaldrive")
                    } description: {
                        Text("Volumes keep data after a container is deleted.")
                    } actions: {
                        Button("Create a Volume…") { showCreate = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Volumes")
            .navigationSubtitle(Text("\(model.volumes.count) volumes"))
            .searchable(text: $search, placement: .toolbar, prompt: "Search volumes")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Create", systemImage: "plus") { showCreate = true }
                        .help("Create a volume")
                        .disabled(!model.isEngineRunning)
                }
                ToolbarItem {
                    Button("Delete", systemImage: "trash") { pendingDelete = Array(selection) }
                        .help("Delete")
                        .disabled(selection.isEmpty)
                }
            }
            .navigationDestination(for: String.self) { name in
                VolumeDetailView(name: name)
            }
            .sheet(isPresented: $showCreate) { CreateVolumeSheet() }
            .confirmationDialog(
                deleteTitle,
                isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
            ) {
                Button("Delete", role: .destructive) {
                    let names = pendingDelete
                    selection.subtract(names)
                    Task { await model.perform(String(localized: "Couldn’t Delete Volume")) { try await $0.deleteVolumes(names) } }
                }
            } message: {
                Text("All data in the volume is erased. This can’t be undone.")
            }
        }
        .onAppear {
            if DemoMode.isEnabled, let id = DemoMode.openContainer, path.isEmpty, DemoMode.section == "volumes" {
                path = [id]
            }
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { volume in
                Label {
                    Text(volume.name).fontWeight(.medium)
                } icon: {
                    Image(systemName: "externaldrive.fill").foregroundStyle(.secondary)
                }
                .help(volume.isAnonymous ? String(localized: "Anonymous volume") : volume.name)
            }
            .width(min: 140, ideal: 220)
            TableColumn("Used By") { volume in
                let users = model.containers(usingVolume: volume.name)
                Text(users.isEmpty ? String(localized: "Unused") : users.map(\.id).joined(separator: ", "))
                    .foregroundStyle(users.isEmpty ? .secondary : .primary)
            }
            .width(min: 80, ideal: 160)
            TableColumn("Format") { volume in
                Text("\(volume.driver) · \(volume.format)").foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)
            TableColumn("Maximum Size") { volume in
                Text(volume.sizeInBytes.map { Formatting.bytes($0) } ?? "—")
                    .monospacedDigit()
            }
            .width(min: 80, ideal: 110)
            TableColumn("Created", value: \.createdSortKey) { volume in
                if let date = volume.creationDate {
                    Text(date, format: .relative(presentation: .named))
                }
            }
            .width(min: 90, ideal: 120)
        }
        .contextMenu(forSelectionType: VolumeSummary.ID.self) { names in
            if names.count == 1, let name = names.first {
                Button("Browse Files") { path.append(name) }
                Divider()
            }
            Button("Delete…", role: .destructive) { pendingDelete = Array(names) }
                .disabled(names.isEmpty)
        } primaryAction: { names in
            if let name = names.first { path.append(name) }
        }
        .onDeleteCommand { pendingDelete = Array(selection) }
    }

    private var deleteTitle: String {
        pendingDelete.count == 1
            ? String(localized: "Delete volume “\(pendingDelete[0])”?")
            : String(localized: "Delete \(pendingDelete.count) volumes?")
    }
}

struct VolumeDetailView: View {
    enum Tab: Hashable { case overview, files, inspect }

    let name: String
    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .files

    var body: some View {
        Group {
            if let volume = model.volumes.first(where: { $0.name == name }) {
                switch tab {
                case .overview: overview(volume)
                case .files: FileBrowserView(source: .volume(name))
                case .inspect: InspectView { engine in try await engine.inspectVolume(name) }
                }
            } else {
                ContentUnavailableView("Volume Not Found", systemImage: "externaldrive")
            }
        }
        .navigationTitle(name)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("Overview").tag(Tab.overview)
                    Text("Files").tag(Tab.files)
                    Text("Inspect").tag(Tab.inspect)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
    }

    private func overview(_ volume: VolumeSummary) -> some View {
        Form {
            Section("Volume") {
                DetailRow("Name", volume.name)
                DetailRow("Driver", volume.driver)
                DetailRow("Format", volume.format)
                DetailRow("Maximum Size", volume.sizeInBytes.map { Formatting.bytes($0) } ?? "")
                DetailRow(label: "Created") {
                    if let date = volume.creationDate { Text(date, format: .dateTime) } else { Text("—") }
                }
                DetailRow(label: "Disk Image") {
                    HStack {
                        Text(volume.source).lineLimit(1).truncationMode(.middle)
                        Button("Show in Finder", systemImage: "magnifyingglass.circle") {
                            Finder.reveal(URL(fileURLWithPath: volume.source))
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section("Used By") {
                let users = model.containers(usingVolume: volume.name)
                if users.isEmpty {
                    Text("No containers use this volume.").foregroundStyle(.secondary)
                }
                ForEach(users) { container in
                    HStack {
                        StatusDot(state: container.state)
                        Text(container.id)
                        Spacer()
                        Text(container.mounts.first { $0.source == volume.name }?.destination ?? "")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !volume.labels.isEmpty {
                Section("Labels") {
                    ForEach(volume.labels.sorted(by: { $0.key < $1.key }), id: \.key) { DetailRow($0.key, $0.value) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct CreateVolumeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var size = ""
    @State private var isCreating = false

    private var nameIsValid: Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Volume").font(.title2.weight(.semibold))
            Form {
                TextField("Name", text: $name, prompt: Text("my-data"))
                Picker("Maximum Size", selection: $size) {
                    Text("Default (512 GB)").tag("")
                    ForEach(["1G", "5G", "10G", "50G", "100G"], id: \.self) { value in
                        Text(value.replacingOccurrences(of: "G", with: " GB")).tag(value)
                    }
                }
            }
            Text("The volume takes up space only for the data written to it.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    isCreating = true
                    let name = name, size = size
                    Task {
                        let ok = await model.perform(String(localized: "Couldn’t Create Volume")) {
                            try await $0.createVolume(name: name, size: size)
                        }
                        isCreating = false
                        if ok { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!nameIsValid || isCreating)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
