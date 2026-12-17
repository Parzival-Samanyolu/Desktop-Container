import Foundation

public enum CLIError: Error, LocalizedError, Equatable, Sendable {
    /// The `container` binary could not be found.
    case notInstalled
    /// The program could not be started at all.
    case launchFailed(executable: String, underlying: String)
    /// The program ran but exited with a nonzero status.
    case failed(arguments: [String], exitCode: Int32, message: String)
    /// The program's output could not be decoded.
    case decoding(arguments: [String], message: String)
    /// The engine (`container-apiserver`) is not running.
    case engineNotRunning
    /// The program didn't finish in time and was stopped.
    case timedOut(arguments: [String], seconds: Int)

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "The container command-line tool is not installed."
        case .launchFailed(let executable, let underlying):
            "Could not launch \(executable): \(underlying)"
        case .failed(_, _, let message):
            message.isEmpty ? "The command failed." : Self.clean(message)
        case .decoding(_, let message):
            "Unexpected output from the container tool: \(message)"
        case .engineNotRunning:
            "The container engine is not running."
        case .timedOut(let arguments, let seconds):
            "“container \(arguments.prefix(2).joined(separator: " "))” didn’t finish within \(seconds) seconds."
        }
    }

    public var failureReason: String? {
        switch self {
        case .failed(let arguments, let exitCode, _):
            "container \(arguments.joined(separator: " ")) exited with status \(exitCode)."
        default:
            nil
        }
    }

    /// Strips log prefixes such as `Error: ` from CLI messages so they read well in an alert.
    static func clean(_ message: String) -> String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Error: ", "error: "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if let first = text.first, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        return text
    }
}
