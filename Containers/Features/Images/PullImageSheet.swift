import ContainersKit
import SwiftUI

struct PullImageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var reference = ""
    @State private var platform = ""
    @State private var output: [String] = []
    @State private var pullTask: Task<Void, Never>?
    @State private var error: String?

    private var isPulling: Bool { pullTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pull an Image")
                .font(.title2.weight(.semibold))
            Form {
                TextField("Image", text: $reference, prompt: Text("nginx:latest or ghcr.io/org/app:tag"))
                    .onSubmit(pull)
                Picker("Platform", selection: $platform) {
                    Text("This Mac (linux/arm64)").tag("")
                    Text("linux/amd64 (needs Rosetta)").tag("linux/amd64")
                }
            }
            .disabled(isPulling)

            if isPulling || !output.isEmpty || error != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if isPulling {
                        ProgressView().progressViewStyle(.linear)
                    }
                    ScrollView {
                        Text(output.suffix(200).joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: 110)
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack {
                Spacer()
                Button(isPulling ? "Stop" : "Cancel", role: .cancel) {
                    if let pullTask {
                        pullTask.cancel()
                        self.pullTask = nil
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.cancelAction)
                Button("Pull", action: pull)
                    .keyboardShortcut(.defaultAction)
                    .disabled(reference.trimmingCharacters(in: .whitespaces).isEmpty || isPulling)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func pull() {
        let reference = reference.trimmingCharacters(in: .whitespaces)
        guard !reference.isEmpty, let engine = model.engine, pullTask == nil else { return }
        output = []
        error = nil
        let platform = platform
        pullTask = Task {
            do {
                for try await line in engine.pull(reference, platform: platform) {
                    output.append(line)
                }
                if Task.isCancelled {
                    pullTask = nil
                    return
                }
                model.refreshSoon()
                pullTask = nil
                dismiss()
            } catch is CancellationError {
                pullTask = nil
            } catch {
                self.error = error.localizedDescription
                pullTask = nil
            }
        }
    }
}
