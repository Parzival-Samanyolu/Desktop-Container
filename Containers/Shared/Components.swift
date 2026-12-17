import AppKit
import ContainersKit
import SwiftUI

/// A colored dot for a container's state, like the status lights in Activity Monitor.
struct StatusDot: View {
    var state: ContainerState

    var body: some View {
        Circle()
            .fill(color.gradient)
            .frame(width: 8, height: 8)
            .accessibilityLabel(state.label)
    }

    private var color: Color {
        switch state {
        case .running: .green
        case .stopping: .orange
        case .stopped: .secondary
        case .unknown: .yellow
        }
    }
}

extension ContainerState {
    var label: String {
        switch self {
        case .running: String(localized: "Running")
        case .stopping: String(localized: "Stopping")
        case .stopped: String(localized: "Stopped")
        case .unknown: String(localized: "Unknown")
        }
    }
}

extension ContainerSummary {
    /// For sorting; containers that never started sort last.
    var startedSortKey: Date { startedDate ?? .distantPast }
    var memorySortKey: Int64 { Int64(clamping: memoryBytes) }
}

extension ImageSummary {
    var nameSortKey: String { parsedReference.name }
    var tagSortKey: String { parsedReference.tag ?? "" }
    var createdSortKey: Date { creationDate ?? .distantPast }
}

extension VolumeSummary {
    var createdSortKey: Date { creationDate ?? .distantPast }
}

/// Shown instead of a resource list while the engine is stopped.
struct EngineStoppedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Engine Not Running", systemImage: "power.circle")
        } description: {
            Text("Start the container engine to see and run containers.")
        } actions: {
            if let transition = model.engineTransition {
                ProgressView(transition)
                    .controlSize(.small)
            } else {
                Button("Start Engine") {
                    Task { await model.startEngine() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// Wraps a resource list: shows the stopped-engine screen, an empty state, or the content.
struct ResourceContainer<Content: View, Empty: View>: View {
    @Environment(AppModel.self) private var model
    var isEmpty: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var empty: Empty

    var body: some View {
        if model.engineStatus != nil && !model.isEngineRunning {
            EngineStoppedView()
        } else {
            content
                .overlay {
                    if isEmpty { empty }
                }
        }
    }
}

/// Pretty-printed JSON from an `inspect` command, selectable and copyable.
struct InspectView: View {
    var load: @Sendable (ContainerEngine) async throws -> String
    @Environment(AppModel.self) private var model
    @State private var text: String?
    @State private var error: String?

    var body: some View {
        Group {
            if let text {
                ScrollView([.vertical, .horizontal]) {
                    Text(text)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .overlay(alignment: .topTrailing) {
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .padding(10)
                    .help("Copy JSON")
                }
            } else if let error {
                ContentUnavailableView("Couldn’t Load Details", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard let engine = model.engine else { return }
            do {
                text = try await load(engine)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// A label/value row for overview screens.
struct DetailRow<Value: View>: View {
    var label: LocalizedStringKey
    @ViewBuilder var value: Value

    var body: some View {
        LabeledContent(label) {
            value
                .textSelection(.enabled)
        }
    }
}

extension DetailRow where Value == Text {
    init(_ label: LocalizedStringKey, _ text: String) {
        self.label = label
        self.value = Text(text.isEmpty ? "—" : text)
    }
}

/// A rounded badge for tags like a platform or a mount mode.
struct Tag: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }
}

enum Finder {
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static var downloadsFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }
}
