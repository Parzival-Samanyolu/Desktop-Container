import AppKit
import ContainersKit
import SwiftUI
import UniformTypeIdentifiers

/// A Finder-style browser for the files in a running container or in a volume.
struct FileBrowserView: View {
    enum Source: Hashable {
        case container(String)
        case volume(String)

        var title: String {
            switch self {
            case .container(let id): id
            case .volume(let name): name
            }
        }
    }

    let source: Source
    @Environment(AppModel.self) private var model
    @State private var location: FileLocation?
    @State private var path = "/"
    @State private var backStack: [String] = []
    @State private var forwardStack: [String] = []
    @State private var entries: [FileEntry] = []
    @State private var selection = Set<FileEntry.ID>()
    @State private var sortOrder = [KeyPathComparator(\FileEntry.name)]
    @State private var showHidden = false
    @State private var isLoading = false
    @State private var status: String?
    @State private var error: String?
    @State private var isImporting = false
    @State private var pendingDelete: [FileEntry] = []
    @State private var isNamingFolder = false
    @State private var newFolderName = ""

    private var rows: [FileEntry] {
        let visible = entries.filter { showHidden || !$0.isHidden }.sorted(using: sortOrder)
        // Folders on top, like Finder's "Keep folders on top".
        return visible.filter(\.isDirectoryLike) + visible.filter { !$0.isDirectoryLike }
    }

    private var selectedEntries: [FileEntry] { entries.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            content
            Divider()
            pathBar
        }
        .task(id: source) { await open() }
        .onDisappear { closeHelper() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { upload(urls) }
        }
        .confirmationDialog(
            pendingDelete.count == 1
                ? String(localized: "Delete “\(pendingDelete.first?.name ?? "")”?")
                : String(localized: "Delete \(pendingDelete.count) items?"),
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
        ) {
            Button("Delete", role: .destructive) { delete(pendingDelete) }
        } message: {
            Text("Items are deleted immediately inside the container. This can’t be undone.")
        }
        .alert("New Folder", isPresented: $isNamingFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { makeFolder(newFolderName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Parts

    private var controlBar: some View {
        HStack(spacing: 12) {
            ControlGroup {
                Button("Back", systemImage: "chevron.left") { goBack() }
                    .disabled(backStack.isEmpty)
                Button("Forward", systemImage: "chevron.right") { goForward() }
                    .disabled(forwardStack.isEmpty)
            }
            .fixedSize()
            Button("Enclosing Folder", systemImage: "arrow.turn.left.up") { navigate(to: parent(of: path)) }
                .disabled(path == "/")
            Text(path == "/" ? source.title : (path as NSString).lastPathComponent)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            if let status {
                ProgressView().controlSize(.small)
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Hidden Files", systemImage: "eye", isOn: $showHidden)
                .help("Show hidden files")
            Button("New Folder", systemImage: "folder.badge.plus") {
                newFolderName = String(localized: "untitled folder")
                isNamingFolder = true
            }
            .help("New folder")
            Button("Upload", systemImage: "square.and.arrow.up") { isImporting = true }
                .help("Upload files from your Mac (or drag them in)")
            Button("Download", systemImage: "square.and.arrow.down") { download(selectedEntries) }
                .help("Download to the Downloads folder")
                .disabled(selection.isEmpty)
            Button("Delete", systemImage: "trash") { pendingDelete = selectedEntries }
                .help("Delete")
                .disabled(selection.isEmpty)
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                .help("Refresh")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(location == nil)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if location == nil {
            if let error {
                ContentUnavailableView("Can’t Browse Files", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    if case .volume = source {
                        Text("Preparing the volume…").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { entry in
                    Label {
                        Text(entry.name)
                            .foregroundStyle(entry.isHidden ? .secondary : .primary)
                    } icon: {
                        Image(systemName: icon(for: entry))
                            .foregroundStyle(entry.isDirectoryLike ? Color.accentColor : Color.secondary)
                    }
                }
                .width(min: 180, ideal: 320)
                TableColumn("Date Modified", value: \.modified) { entry in
                    Text(entry.modified, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 160)
                TableColumn("Size", value: \.size) { entry in
                    Text(entry.isDirectoryLike ? "--" : Formatting.bytes(entry.size))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 80)
                TableColumn("Permissions") { entry in
                    Text(entry.permissions)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 110)
            }
            .contextMenu(forSelectionType: FileEntry.ID.self) { ids in
                let items = entries.filter { ids.contains($0.id) }
                if items.count == 1, let item = items.first {
                    Button("Open") { open(item) }
                    Divider()
                }
                Button("Download") { download(items) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
                }
                Divider()
                Button("Delete…", role: .destructive) { pendingDelete = items }
            } primaryAction: { ids in
                if ids.count == 1, let item = entries.first(where: { ids.contains($0.id) }) { open(item) }
            }
            .onDeleteCommand { pendingDelete = selectedEntries }
            .dropDestination(for: URL.self) { urls, _ in
                upload(urls)
                return true
            }
            .overlay {
                if let error {
                    ContentUnavailableView("Can’t Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if rows.isEmpty && !isLoading {
                    ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Drag files here to upload them."))
                }
            }
        }
    }

    /// Path components as buttons, like Finder's path bar.
    private var pathBar: some View {
        let components = path.split(separator: "/").map(String.init)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { navigate(to: "/") } label: {
                    Label(source.title, systemImage: rootIcon)
                }
                ForEach(components.indices, id: \.self) { index in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Button {
                        navigate(to: "/" + components[...index].joined(separator: "/"))
                    } label: {
                        Label(components[index], systemImage: "folder.fill")
                    }
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private var rootIcon: String {
        switch source {
        case .container: "shippingbox.fill"
        case .volume: "externaldrive.fill"
        }
    }

    private func icon(for entry: FileEntry) -> String {
        switch entry.kind {
        case .directory: "folder.fill"
        case .symlink: entry.isDirectoryLike ? "folder.badge.questionmark" : "arrowshape.turn.up.right"
        case .file: "doc"
        case .other: "questionmark.square.dashed"
        }
    }

    // MARK: Navigation

    private func open() async {
        guard let files = model.files else { return }
        error = nil
        do {
            switch source {
            case .container(let id):
                location = FileLocation(containerID: id)
            case .volume(let name):
                location = try await files.open(volume: name, containers: model.containers)
            }
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func closeHelper() {
        guard let location, location.isHelper, let files = model.files else { return }
        Task { await files.close(location) }
        self.location = nil
    }

    private func load() async {
        guard let files = model.files, let location else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await files.list(location, path: path)
            error = nil
        } catch {
            entries = []
            self.error = error.localizedDescription
        }
        selection = selection.filter { id in entries.contains { $0.id == id } }
    }

    private func navigate(to newPath: String, recordHistory: Bool = true) {
        guard newPath != path else { return }
        if recordHistory {
            backStack.append(path)
            forwardStack.removeAll()
        }
        path = newPath
        selection.removeAll()
        Task { await load() }
    }

    private func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(path)
        navigate(to: previous, recordHistory: false)
    }

    private func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(path)
        navigate(to: next, recordHistory: false)
    }

    private func parent(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    // MARK: Actions

    private func open(_ entry: FileEntry) {
        if entry.isDirectoryLike {
            navigate(to: entry.path)
            return
        }
        // Copy the file to a temporary folder and open it with its default app.
        guard let files = model.files, let location else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContainersPreview-\(UUID().uuidString)", isDirectory: true)
        run(String(localized: "Opening…")) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await files.download(location, path: entry.path, to: folder)
            NSWorkspace.shared.open(folder.appendingPathComponent(entry.name))
        }
    }

    private func download(_ items: [FileEntry]) {
        guard let files = model.files, let location, !items.isEmpty else { return }
        let destination = Finder.downloadsFolder
        run(String(localized: "Downloading…")) {
            for item in items {
                try await files.download(location, path: item.path, to: destination)
            }
            if let first = items.first {
                Finder.reveal(destination.appendingPathComponent(first.name))
            }
        }
    }

    private func upload(_ urls: [URL]) {
        guard let files = model.files, let location, !urls.isEmpty else { return }
        let directory = path
        run(String(localized: "Uploading…")) {
            for url in urls {
                try await files.upload(url, to: location, directory: directory)
            }
        }
    }

    private func delete(_ items: [FileEntry]) {
        guard let files = model.files, let location else { return }
        let paths = items.map(\.path)
        run(String(localized: "Deleting…")) {
            try await files.delete(location, paths: paths)
        }
    }

    private func makeFolder(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let files = model.files, let location, !trimmed.isEmpty, !trimmed.contains("/") else { return }
        let newPath = (path as NSString).appendingPathComponent(trimmed)
        run(String(localized: "Creating folder…")) {
            try await files.makeDirectory(location, path: newPath)
        }
    }

    /// Runs a file operation with a status message, then reloads the folder.
    private func run(_ message: String, _ operation: @escaping @MainActor () async throws -> Void) {
        status = message
        Task {
            do {
                try await operation()
            } catch {
                model.show(error, title: String(localized: "File Operation Failed"))
            }
            status = nil
            await load()
        }
    }
}
