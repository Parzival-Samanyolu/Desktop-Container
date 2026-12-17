import ContainersKit
import SwiftUI
import UniformTypeIdentifiers

struct RunContainerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var config: RunConfiguration
    @State private var isRunning = false
    @State private var pickingFolderFor: RunConfiguration.Mount.ID?

    private static let memoryChoices = ["", "512M", "1G", "2G", "4G", "8G", "16G"]

    init(initialImage: String) {
        _config = State(initialValue: RunConfiguration(image: initialImage))
    }

    private var canRun: Bool {
        !config.image.trimmingCharacters(in: .whitespaces).isEmpty && !isRunning
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        TextField("Image", text: $config.image, prompt: Text("nginx:latest"))
                        Menu {
                            ForEach(model.images) { image in
                                Button(image.parsedReference.displayName) { config.image = image.reference }
                            }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(model.images.isEmpty)
                        .help("Choose a local image")
                    }
                    TextField("Name", text: $config.name, prompt: Text("Optional"))
                    TextField("Command", text: $config.command, prompt: Text("Image default"))
                } footer: {
                    Text("Images that aren’t on this Mac are pulled first.")
                        .foregroundStyle(.secondary)
                }

                Section("Ports") {
                    ForEach($config.ports) { $port in
                        HStack {
                            TextField("Host", text: $port.hostPort, prompt: Text("8080"))
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            TextField("Container", text: $port.containerPort, prompt: Text("80"))
                            Picker("Protocol", selection: $port.proto) {
                                Text("TCP").tag("tcp")
                                Text("UDP").tag("udp")
                            }
                            .labelsHidden()
                            .fixedSize()
                            removeButton { config.ports.removeAll { $0.id == port.id } }
                        }
                        .labelsHidden()
                    }
                    Button("Add Port", systemImage: "plus") { config.ports.append(.init()) }
                }

                Section("Volumes and Folders") {
                    ForEach($config.mounts) { $mount in
                        HStack {
                            TextField("Source", text: $mount.source, prompt: Text("Volume name or folder"))
                            Menu {
                                ForEach(model.volumes) { volume in
                                    Button(volume.name) { mount.source = volume.name }
                                }
                                if !model.volumes.isEmpty { Divider() }
                                Button("Choose Folder…") { pickingFolderFor = mount.id }
                            } label: {
                                Image(systemName: "folder")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            TextField("Path in Container", text: $mount.destination, prompt: Text("/data"))
                            Toggle("Read-only", isOn: $mount.readOnly)
                                .toggleStyle(.checkbox)
                            removeButton { config.mounts.removeAll { $0.id == mount.id } }
                        }
                        .labelsHidden()
                    }
                    Button("Add Volume or Folder", systemImage: "plus") { config.mounts.append(.init()) }
                }

                Section("Environment Variables") {
                    ForEach($config.environment) { $variable in
                        HStack {
                            TextField("Name", text: $variable.key, prompt: Text("NAME"))
                            Text("=").foregroundStyle(.secondary)
                            TextField("Value", text: $variable.value, prompt: Text("value"))
                            removeButton { config.environment.removeAll { $0.id == variable.id } }
                        }
                        .labelsHidden()
                    }
                    Button("Add Variable", systemImage: "plus") { config.environment.append(.init()) }
                }

                Section("Resources") {
                    Picker("CPUs", selection: $config.cpus) {
                        Text("Default").tag(0)
                        ForEach(1...max(1, ProcessInfo.processInfo.processorCount), id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Memory", selection: $config.memory) {
                        ForEach(Self.memoryChoices, id: \.self) { choice in
                            Text(choice.isEmpty ? String(localized: "Default") : choice.replacingOccurrences(of: "M", with: " MB").replacingOccurrences(of: "G", with: " GB"))
                                .tag(choice)
                        }
                    }
                    Picker("Network", selection: $config.network) {
                        Text("Default").tag("")
                        ForEach(model.networks.filter { !$0.isBuiltin }) { Text($0.name).tag($0.name) }
                    }
                }

                Section {
                    Toggle("Delete when stopped", isOn: $config.removeWhenStopped)
                    Toggle("Use Rosetta for x86-64 programs", isOn: $config.rosetta)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text("Starting…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Run") { run() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRun)
            }
            .padding()
        }
        .frame(width: 600, height: 640)
        .fileImporter(
            isPresented: Binding(get: { pickingFolderFor != nil }, set: { if !$0 { pickingFolderFor = nil } }),
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result, let id = pickingFolderFor,
               let index = config.mounts.firstIndex(where: { $0.id == id }) {
                config.mounts[index].source = url.path
                if config.mounts[index].destination.isEmpty {
                    config.mounts[index].destination = "/\(url.lastPathComponent)"
                }
            }
            pickingFolderFor = nil
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button("Remove", systemImage: "minus.circle.fill", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
    }

    private func run() {
        isRunning = true
        let config = config
        Task {
            let ok = await model.perform(String(localized: "Couldn’t Run Container")) { try await $0.run(config) }
            isRunning = false
            if ok { dismiss() }
        }
    }
}
