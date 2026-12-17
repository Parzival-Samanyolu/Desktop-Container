import ContainersKit
import SwiftUI

/// Storage overview in the style of System Settings › General › Storage.
struct DiskUsageView: View {
    enum Category: String, CaseIterable, Identifiable {
        case images, containers, volumes
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .images: "Images"
            case .containers: "Containers"
            case .volumes: "Volumes"
            }
        }

        var systemImage: String {
            switch self {
            case .images: "square.stack.3d.up.fill"
            case .containers: "shippingbox.fill"
            case .volumes: "externaldrive.fill"
            }
        }

        var color: Color {
            switch self {
            case .images: .blue
            case .containers: .orange
            case .volumes: .purple
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var cleanup: Category?
    @State private var removeAllUnusedImages = true

    var body: some View {
        ResourceContainer(isEmpty: false) {
            if let usage = model.diskUsage {
                Form {
                    Section {
                        StorageBar(usage: usage)
                    }
                    Section {
                        ForEach(Category.allCases) { category in
                            row(category, stats: stats(category, in: usage))
                        }
                    } footer: {
                        Text("Reclaimable space is used only by stopped containers and by images and volumes that no container uses.")
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
            } else {
                ProgressView("Calculating…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } empty: {
            EmptyView()
        }
        .navigationTitle("Disk Usage")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refreshDiskUsage() } }
            }
        }
        .task(id: model.isEngineRunning) { await model.refreshDiskUsage() }
        .sheet(item: $cleanup) { category in
            CleanupSheet(category: category)
        }
    }

    private func stats(_ category: Category, in usage: DiskUsage) -> DiskUsage.Category {
        switch category {
        case .images: usage.images
        case .containers: usage.containers
        case .volumes: usage.volumes
        }
    }

    private func row(_ category: Category, stats: DiskUsage.Category) -> some View {
        HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(category.color.gradient, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title).font(.headline)
                Text("\(stats.total) total, \(stats.active) in use")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatting.bytes(stats.sizeInBytes)).monospacedDigit()
                Text("\(Formatting.bytes(stats.reclaimable)) reclaimable")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button("Clean Up…") { cleanup = category }
                .disabled(stats.reclaimable == 0 && stats.total == stats.active)
        }
        .padding(.vertical, 4)
    }
}

/// A segmented bar showing how space divides between images, containers and volumes.
struct StorageBar: View {
    var usage: DiskUsage

    private struct Segment: Identifiable {
        var category: DiskUsageView.Category
        var bytes: UInt64
        var id: DiskUsageView.Category { category }
    }

    private var segments: [Segment] {
        [
            Segment(category: .images, bytes: usage.images.sizeInBytes),
            Segment(category: .containers, bytes: usage.containers.sizeInBytes),
            Segment(category: .volumes, bytes: usage.volumes.sizeInBytes),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Containers Storage").font(.headline)
                Spacer()
                Text("\(Formatting.bytes(usage.totalBytes)) used")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(segments) { segment in
                        if segment.bytes > 0 {
                            Rectangle()
                                .fill(segment.category.color.gradient)
                                .frame(width: max(4, proxy.size.width * CGFloat(segment.bytes) / CGFloat(max(usage.totalBytes, 1))))
                        }
                    }
                    if usage.totalBytes == 0 {
                        Rectangle().fill(.quaternary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 22)
            HStack(spacing: 16) {
                ForEach(segments) { segment in
                    HStack(spacing: 6) {
                        Circle().fill(segment.category.color).frame(width: 8, height: 8)
                        Text(segment.category.title).font(.callout)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Lists exactly what a cleanup removes before doing it.
struct CleanupSheet: View {
    let category: DiskUsageView.Category
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var includeTaggedImages = false
    @State private var isWorking = false

    /// What the matching `prune` command removes, computed from the current lists.
    private var items: [String] {
        switch category {
        case .containers:
            return model.containers.filter { !$0.state.isRunning }.map(\.id)
        case .volumes:
            let used = Set(model.containers.flatMap(\.volumeNames))
            return model.volumes.filter { !used.contains($0.name) }.map(\.name)
        case .images:
            let unused = model.images.filter { model.containers(using: $0).isEmpty }
            let candidates = includeTaggedImages ? unused : unused.filter { $0.parsedReference.tag == nil }
            return candidates.map(\.parsedReference.displayName)
        }
    }

    private var title: LocalizedStringKey {
        switch category {
        case .containers: "Remove Stopped Containers"
        case .volumes: "Remove Unused Volumes"
        case .images: "Remove Unused Images"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.weight(.semibold))
            if category == .images {
                Toggle("Include tagged images that no container uses", isOn: $includeTaggedImages)
            }
            if category == .volumes {
                Label("Data in these volumes is erased.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Text(items.isEmpty ? "Nothing to remove." : "These items will be removed:")
                .foregroundStyle(.secondary)
            List(items, id: \.self) { item in
                Text(item)
            }
            .frame(minHeight: 160)
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Remove", role: .destructive) { remove() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(items.isEmpty || isWorking)
            }
        }
        .padding(20)
        .frame(width: 440, height: 420)
    }

    private func remove() {
        isWorking = true
        let category = category
        let all = includeTaggedImages
        Task {
            let ok = await model.perform(String(localized: "Cleanup Failed")) { engine in
                switch category {
                case .containers: try await engine.pruneContainers()
                case .volumes: try await engine.pruneVolumes()
                case .images: try await engine.pruneImages(all: all)
                }
            }
            await model.refreshDiskUsage()
            isWorking = false
            if ok { dismiss() }
        }
    }
}
