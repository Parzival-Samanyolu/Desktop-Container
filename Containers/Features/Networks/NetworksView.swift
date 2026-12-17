import ContainersKit
import SwiftUI

struct NetworksView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<NetworkSummary.ID>()
    @State private var sortOrder = [KeyPathComparator(\NetworkSummary.name)]
    @State private var showCreate = false
    @State private var pendingDelete: [String] = []
    @State private var inspecting: String?

    private var rows: [NetworkSummary] { model.networks.sorted(using: sortOrder) }
    private var deletable: [String] {
        model.networks.filter { selection.contains($0.id) && !$0.isBuiltin }.map(\.name)
    }

    var body: some View {
        ResourceContainer(isEmpty: rows.isEmpty) {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { network in
                    HStack(spacing: 6) {
                        Image(systemName: "network").foregroundStyle(.secondary)
                        Text(network.name).fontWeight(.medium)
                        if network.isBuiltin { Tag(String(localized: "Default")) }
                    }
                }
                .width(min: 140, ideal: 200)
                TableColumn("Mode", value: \.mode) { network in
                    Text(network.mode == "hostOnly" ? String(localized: "Host only") : network.mode.uppercased())
                }
                .width(min: 70, ideal: 90)
                TableColumn("Subnet") { network in
                    Text(network.ipv4Subnet ?? "—").monospacedDigit()
                }
                .width(min: 110, ideal: 140)
                TableColumn("Gateway") { network in
                    Text(network.ipv4Gateway ?? "—").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 100, ideal: 120)
                TableColumn("Containers") { network in
                    let attached = model.containers(onNetwork: network.name)
                    Text(attached.isEmpty ? "—" : attached.map(\.id).joined(separator: ", "))
                        .foregroundStyle(attached.isEmpty ? .secondary : .primary)
                }
                .width(min: 90, ideal: 180)
            }
            .contextMenu(forSelectionType: NetworkSummary.ID.self) { names in
                if names.count == 1, let name = names.first {
                    Button("Inspect") { inspecting = name }
                    Divider()
                }
                let removable = model.networks.filter { names.contains($0.id) && !$0.isBuiltin }.map(\.name)
                Button("Delete…", role: .destructive) { pendingDelete = removable }
                    .disabled(removable.isEmpty)
            } primaryAction: { names in
                inspecting = names.first
            }
            .onDeleteCommand { pendingDelete = deletable }
        } empty: {
            ContentUnavailableView("No Networks", systemImage: "network")
        }
        .navigationTitle("Networks")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Create", systemImage: "plus") { showCreate = true }
                    .help("Create a network")
                    .disabled(!model.isEngineRunning)
            }
            ToolbarItem {
                Button("Delete", systemImage: "trash") { pendingDelete = deletable }
                    .help("Delete")
                    .disabled(deletable.isEmpty)
            }
        }
        .sheet(isPresented: $showCreate) { CreateNetworkSheet() }
        .sheet(item: Binding(get: { inspecting.map(InspectTarget.init) }, set: { inspecting = $0?.id })) { target in
            VStack(spacing: 0) {
                InspectView { engine in try await engine.inspectNetwork(target.id) }
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { inspecting = nil }.keyboardShortcut(.defaultAction)
                }
                .padding()
            }
            .frame(width: 560, height: 480)
        }
        .confirmationDialog(
            pendingDelete.count == 1
                ? String(localized: "Delete network “\(pendingDelete.first ?? "")”?")
                : String(localized: "Delete \(pendingDelete.count) networks?"),
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
        ) {
            Button("Delete", role: .destructive) {
                let names = pendingDelete
                selection.subtract(names)
                Task { await model.perform(String(localized: "Couldn’t Delete Network")) { try await $0.deleteNetworks(names) } }
            }
        } message: {
            Text("Containers on this network must be stopped first.")
        }
    }
}

private struct InspectTarget: Identifiable {
    let id: String
}

struct CreateNetworkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var subnet = ""
    @State private var hostOnly = false
    @State private var isCreating = false

    private var nameIsValid: Bool {
        name.range(of: #"^[a-z0-9](?:[a-z0-9._-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Network").font(.title2.weight(.semibold))
            Form {
                TextField("Name", text: $name, prompt: Text("backend"))
                TextField("Subnet", text: $subnet, prompt: Text("Automatic, e.g. 192.168.100.0/24"))
                Toggle("Host only (no internet access)", isOn: $hostOnly)
            }
            Text("Containers on the same network can reach each other by name.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    isCreating = true
                    let name = name, subnet = subnet, hostOnly = hostOnly
                    Task {
                        let ok = await model.perform(String(localized: "Couldn’t Create Network")) {
                            try await $0.createNetwork(name: name, subnet: subnet, hostOnly: hostOnly)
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
