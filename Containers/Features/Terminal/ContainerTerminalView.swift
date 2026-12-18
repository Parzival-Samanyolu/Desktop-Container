import AppKit
import ContainersKit
@preconcurrency import SwiftTerm
import SwiftUI

/// An interactive shell inside a running container: `container exec -it <id> sh` in a
/// pseudo-terminal.
struct ContainerTerminalView: View {
    let containerID: String
    @Environment(AppModel.self) private var model
    @State private var session = UUID()
    @State private var ended = false
    @State private var exitCode: Int32?

    var body: some View {
        if case .found(let cli) = model.cliState, !DemoMode.isEnabled {
            ZStack(alignment: .bottom) {
                TerminalHost(
                    executable: cli,
                    arguments: TerminalCommand.arguments(containerID: containerID),
                    onExit: { code in
                        exitCode = code
                        ended = true
                    })
                    .id(session)
                    .padding(.leading, 8)
                    .padding(.vertical, 4)
                    .background(Color(nsColor: .textBackgroundColor))

                if ended {
                    HStack(spacing: 12) {
                        Image(systemName: "terminal")
                            .foregroundStyle(.secondary)
                        Text(endedMessage)
                        Spacer()
                        Button("Reconnect") {
                            ended = false
                            exitCode = nil
                            session = UUID()
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.bar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: ended)
        } else {
            ContentUnavailableView(
                "Terminal Unavailable",
                systemImage: "terminal",
                description: Text("Containers can’t find the container command-line tool."))
        }
    }

    private var endedMessage: String {
        if let exitCode, exitCode != 0 {
            return String(localized: "The shell ended with exit code \(exitCode).")
        }
        return String(localized: "The shell ended.")
    }
}

/// Hosts SwiftTerm's terminal view, which runs the process in a pseudo-terminal.
private struct TerminalHost: NSViewRepresentable {
    let executable: URL
    let arguments: [String]
    let onExit: (Int32?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onExit: onExit)
    }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        view.processDelegate = context.coordinator
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = .textBackgroundColor
        view.nativeForegroundColor = .textColor
        view.caretColor = .controlAccentColor
        view.optionAsMetaKey = true

        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment.removeValue(forKey: "NO_COLOR")
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        view.startProcess(
            executable: executable.path,
            args: arguments,
            environment: environment.map { "\($0.key)=\($0.value)" },
            execName: nil)

        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {
        context.coordinator.onExit = onExit
    }

    static func dismantleNSView(_ view: LocalProcessTerminalView, coordinator: Coordinator) {
        // Leaving the tab ends the shell. The container keeps running.
        coordinator.onExit = nil
        view.terminate()
    }

    /// SwiftTerm calls these on the main queue.
    @MainActor
    final class Coordinator: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
        var onExit: ((Int32?) -> Void)?

        init(onExit: @escaping (Int32?) -> Void) {
            self.onExit = onExit
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            onExit?(exitCode)
        }
    }
}
