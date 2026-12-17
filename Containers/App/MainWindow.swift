import ContainersKit
import SwiftUI

enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case containers, images, volumes, networks, diskUsage, system

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .containers: "Containers"
        case .images: "Images"
        case .volumes: "Volumes"
        case .networks: "Networks"
        case .diskUsage: "Disk Usage"
        case .system: "Engine"
        }
    }

    var systemImage: String {
        switch self {
        case .containers: "shippingbox"
        case .images: "square.stack.3d.up"
        case .volumes: "externaldrive"
        case .networks: "network"
        case .diskUsage: "chart.pie"
        case .system: "cpu"
        }
    }
}

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.onboardingComplete) private var onboardingComplete = false
    @SceneStorage("sidebarSelection") private var selection: SidebarItem = .containers

    var body: some View {
        @Bindable var model = model
        content
            .frame(minWidth: 820, minHeight: 520)
            .onAppear {
                model.mainWindowVisible = true
                if DemoMode.isEnabled, let section = DemoMode.section, let item = SidebarItem(rawValue: section) {
                    selection = item
                }
            }
            .onDisappear { model.mainWindowVisible = false }
            .alert(
                model.lastError?.title ?? "",
                isPresented: Binding(
                    get: { model.lastError != nil },
                    set: { if !$0 { model.lastError = nil } }),
                presenting: model.lastError
            ) { _ in
                Button("OK") {}
            } message: { error in
                Text(error.message)
            }
            .sheet(item: $model.pendingSheet) { sheet in
                switch sheet {
                case .run(let image):
                    RunContainerSheet(initialImage: image)
                case .pull:
                    PullImageSheet()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.cliState {
        case .checking:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing:
            OnboardingView()
        case .found:
            if !onboardingComplete && model.engineStatus.map({ !$0.isRunning }) ?? true {
                OnboardingView()
            } else {
                NavigationSplitView {
                    Sidebar(selection: $selection)
                        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
                } detail: {
                    detail
                }
                .onAppear { onboardingComplete = true }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .containers: ContainersView()
        case .images: ImagesView()
        case .volumes: VolumesView()
        case .networks: NetworksView()
        case .diskUsage: DiskUsageView()
        case .system: SystemView()
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem

    var body: some View {
        List(selection: Binding<SidebarItem?>(get: { selection }, set: { if let value = $0 { selection = value } })) {
            Section("Resources") {
                row(.containers, count: model.runningContainers.count)
                row(.images, count: model.images.count)
                row(.volumes, count: model.volumes.count)
                row(.networks, count: model.networks.count)
            }
            Section("System") {
                row(.diskUsage, count: 0)
                row(.system, count: 0)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            EngineStatusFooter()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
    }

    private func row(_ item: SidebarItem, count: Int) -> some View {
        Label(item.title, systemImage: item.systemImage)
            .badge(count)
            .tag(item)
    }
}

/// The engine light at the bottom of the sidebar.
struct EngineStatusFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            if model.engineTransition != nil {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(model.isEngineRunning ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(statusText)
                    .font(.callout)
                if let version = model.cliVersion {
                    Text("container \(version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        if let transition = model.engineTransition { return transition }
        switch model.engineStatus {
        case .running: return String(localized: "Engine running")
        case .stopped, .unregistered: return String(localized: "Engine stopped")
        case nil: return String(localized: "Checking…")
        }
    }
}
