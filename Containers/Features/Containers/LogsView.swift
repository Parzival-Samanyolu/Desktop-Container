import AppKit
import ContainersKit
import SwiftUI

/// Streams `container logs --follow` into a scrolling, searchable view.
struct LogsView: View {
    struct Line: Identifiable, Equatable {
        let id: Int
        let text: String
    }

    let containerID: String
    @Environment(AppModel.self) private var model
    @State private var lines: [Line] = []
    @State private var filter = ""
    @State private var followTail = true
    @State private var bootLog = false
    @State private var error: String?
    @State private var nextID = 0

    private let maxLines = 10_000

    private var visible: [Line] {
        filter.isEmpty ? lines : lines.filter { $0.text.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { line in
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: lines.last?.id) { _, last in
                    if followTail, let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            .overlay {
                if lines.isEmpty {
                    if let error {
                        ContentUnavailableView("Couldn’t Load Logs", systemImage: "exclamationmark.triangle", description: Text(error))
                    } else {
                        ContentUnavailableView("No Output Yet", systemImage: "text.alignleft",
                                               description: Text("Output from the container appears here."))
                    }
                }
            }
        }
        .task(id: bootLog) { await stream() }
    }

    private var controls: some View {
        HStack {
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
            Picker("Source", selection: $bootLog) {
                Text("Output").tag(false)
                Text("Boot Log").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .labelsHidden()
            Spacer()
            Toggle("Follow", isOn: $followTail)
                .toggleStyle(.checkbox)
            Button("Copy", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(visible.map(\.text).joined(separator: "\n"), forType: .string)
            }
            .help("Copy visible lines")
            Button("Clear", systemImage: "trash") { lines.removeAll() }
                .help("Clear the view (the log itself is kept)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func stream() async {
        lines.removeAll()
        error = nil
        guard let engine = model.engine else { return }
        do {
            for try await text in engine.logs(containerID, follow: true, tail: 1000, boot: bootLog) {
                lines.append(Line(id: nextID, text: text))
                nextID += 1
                if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
