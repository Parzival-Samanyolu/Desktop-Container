import ContainersKit
import SwiftUI

struct ImagesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<ImageSummary.ID>()
    @State private var sortOrder = [KeyPathComparator(\ImageSummary.nameSortKey)]
    @State private var search = ""
    @State private var path: [String] = []
    @State private var pendingDelete: [ImageSummary] = []

    private var rows: [ImageSummary] {
        model.images
            .filter { search.isEmpty || $0.reference.localizedCaseInsensitiveContains(search) }
            .sorted(using: sortOrder)
    }

    private var selected: [ImageSummary] { model.images.filter { selection.contains($0.id) } }

    var body: some View {
        NavigationStack(path: $path) {
            ResourceContainer(isEmpty: rows.isEmpty) {
                table
            } empty: {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label("No Images", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Pull an image from a registry such as Docker Hub.")
                    } actions: {
                        Button("Pull an Image…") { model.pendingSheet = .pull }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Images")
            .navigationSubtitle(Text("\(model.images.count) images"))
            .searchable(text: $search, placement: .toolbar, prompt: "Search images")
            .toolbar { toolbar }
            .navigationDestination(for: String.self) { id in
                ImageDetailView(imageID: id)
            }
            .confirmationDialog(
                deleteTitle,
                isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
            ) {
                Button("Delete", role: .destructive) { delete(pendingDelete) }
            } message: {
                Text("You can pull the image again later.")
            }
        }
        .onAppear {
            if DemoMode.isEnabled, let id = DemoMode.openContainer, path.isEmpty, DemoMode.section == "images" {
                path = [id]
            }
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.nameSortKey) { image in
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .foregroundStyle(model.containers(using: image).isEmpty ? Color.secondary : Color.accentColor)
                    Text(image.parsedReference.name)
                        .fontWeight(.medium)
                }
                .help(image.reference)
            }
            .width(min: 160, ideal: 260)
            TableColumn("Tag", value: \.tagSortKey) { image in
                Text(image.parsedReference.tag ?? "—")
            }
            .width(min: 60, ideal: 100)
            TableColumn("Image ID", value: \.id) { image in
                Text(image.shortID)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 120)
            TableColumn("Status") { image in
                let users = model.containers(using: image).count
                Text(users == 0 ? String(localized: "Unused") : String(localized: "In use by \(users)"))
                    .foregroundStyle(users == 0 ? .secondary : .primary)
            }
            .width(min: 70, ideal: 100)
            TableColumn("Created", value: \.createdSortKey) { image in
                if let date = image.creationDate {
                    Text(date, format: .relative(presentation: .named))
                }
            }
            .width(min: 90, ideal: 120)
            TableColumn("Size", value: \.size) { image in
                Text(Formatting.bytes(image.size))
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90)
        }
        .contextMenu(forSelectionType: ImageSummary.ID.self) { ids in
            let images = model.images.filter { ids.contains($0.id) }
            if images.count == 1, let image = images.first {
                Button("Run…") { model.pendingSheet = .run(image: image.reference) }
                Button("Show Details") { path.append(image.id) }
                Button("Copy Name") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(image.reference, forType: .string)
                }
                Button("Pull Again") { repull(image.reference) }
                Divider()
            }
            Button("Delete…", role: .destructive) { pendingDelete = images }
                .disabled(images.isEmpty)
        } primaryAction: { ids in
            if let id = ids.first { path.append(id) }
        }
        .onDeleteCommand { pendingDelete = selected }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Pull", systemImage: "arrow.down.circle") { model.pendingSheet = .pull }
                .help("Pull an image")
                .disabled(!model.isEngineRunning)
        }
        ToolbarItemGroup {
            Button("Run", systemImage: "play.fill") {
                if let image = selected.first { model.pendingSheet = .run(image: image.reference) }
            }
            .help("Run a container from this image")
            .disabled(selected.count != 1)
            Button("Delete", systemImage: "trash") { pendingDelete = selected }
                .help("Delete")
                .disabled(selected.isEmpty)
        }
    }

    private var deleteTitle: String {
        pendingDelete.count == 1
            ? String(localized: "Delete “\(pendingDelete[0].parsedReference.displayName)”?")
            : String(localized: "Delete \(pendingDelete.count) images?")
    }

    private func delete(_ images: [ImageSummary]) {
        let references = images.map(\.reference)
        selection.subtract(images.map(\.id))
        Task { await model.perform(String(localized: "Couldn’t Delete Image")) { try await $0.deleteImages(references) } }
    }

    private func repull(_ reference: String) {
        Task {
            await model.perform(String(localized: "Couldn’t Pull Image")) { engine in
                for try await _ in engine.pull(reference) {}
            }
        }
    }
}

struct ImageDetailView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, inspect
        var id: String { rawValue }
    }

    let imageID: String
    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .overview

    var body: some View {
        Group {
            if let image = model.images.first(where: { $0.id == imageID }) {
                switch tab {
                case .overview: overview(image)
                case .inspect: InspectView { engine in try await engine.inspectImage(image.reference) }
                }
            } else {
                ContentUnavailableView("Image Not Found", systemImage: "square.stack.3d.up")
            }
        }
        .navigationTitle(model.images.first(where: { $0.id == imageID })?.parsedReference.displayName ?? "")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    Text("Overview").tag(Tab.overview)
                    Text("Inspect").tag(Tab.inspect)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            ToolbarItem {
                Button("Run", systemImage: "play.fill") {
                    if let image = model.images.first(where: { $0.id == imageID }) {
                        model.pendingSheet = .run(image: image.reference)
                    }
                }
            }
        }
    }

    private func overview(_ image: ImageSummary) -> some View {
        Form {
            Section("Image") {
                DetailRow("Reference", image.reference)
                DetailRow("Registry", image.parsedReference.registry)
                DetailRow("Digest", image.digest)
                DetailRow("Media Type", image.mediaType)
                DetailRow(label: "Created") {
                    if let date = image.creationDate { Text(date, format: .dateTime) } else { Text("—") }
                }
                DetailRow("Size", Formatting.bytes(image.size))
            }
            Section("Platforms") {
                ForEach(image.variants, id: \.self) { variant in
                    DetailRow(variant.platform, Formatting.bytes(variant.size))
                }
            }
            Section("Used By") {
                let users = model.containers(using: image)
                if users.isEmpty {
                    Text("No containers use this image.").foregroundStyle(.secondary)
                }
                ForEach(users) { container in
                    HStack {
                        StatusDot(state: container.state)
                        Text(container.id)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
