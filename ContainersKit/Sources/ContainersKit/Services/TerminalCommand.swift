import Foundation

/// The command that opens an interactive shell inside a running container.
public enum TerminalCommand {
    /// Starts bash when the image has it, and plain `sh` otherwise (Alpine, BusyBox, distroless shells).
    public static let shellScript =
        "if command -v bash >/dev/null 2>&1; then exec bash -l; else exec sh -l; fi"

    /// Arguments for `container`, to run inside a pseudo-terminal.
    public static func arguments(containerID: String, user: String? = nil) -> [String] {
        var arguments = ["exec", "--interactive", "--tty", "--env", "TERM=xterm-256color"]
        if let user, !user.isEmpty { arguments += ["--user", user] }
        arguments += [containerID, "sh", "-c", shellScript]
        return arguments
    }
}
