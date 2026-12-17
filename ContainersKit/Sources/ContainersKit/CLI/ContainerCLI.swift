import Foundation

/// The single entry point for running the `container` command-line tool.
///
/// Every service goes through this type, so changes in the CLI's flags or output are
/// absorbed in one layer.
public struct ContainerCLI: Sendable {
    public let executableURL: URL
    public let runner: any CommandRunning

    public init(executableURL: URL, runner: any CommandRunning = ProcessRunner()) {
        self.executableURL = executableURL
        self.runner = runner
    }

    /// Where the official installer puts the tool, followed by other common locations.
    public static let defaultSearchPaths = [
        "/usr/local/bin/container",
        "/opt/homebrew/bin/container",
    ]

    /// Finds the `container` binary: the user's custom path first, then the default locations,
    /// then every directory on `PATH`.
    public static func locate(customPath: String? = nil, fileManager: FileManager = .default) -> URL? {
        var candidates: [String] = []
        if let customPath, !customPath.isEmpty {
            candidates.append((customPath as NSString).expandingTildeInPath)
        }
        candidates += defaultSearchPaths
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        candidates += path.split(separator: ":").map { "\($0)/container" }
        for candidate in candidates where fileManager.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// Runs a command and returns its stdout. Throws `CLIError.failed` on a nonzero exit.
    @discardableResult
    public func run(_ arguments: [String], stdin: Data? = nil, timeout: Duration? = .seconds(60)) async throws -> Data {
        let result = try await runner.run(executableURL, arguments: arguments, stdin: stdin, timeout: timeout)
        guard result.exitCode == 0 else {
            throw Self.failure(arguments, result)
        }
        return result.stdout
    }

    /// Runs a command and returns the raw result, whatever the exit code.
    public func runUnchecked(_ arguments: [String], timeout: Duration? = .seconds(60)) async throws -> CommandResult {
        try await runner.run(executableURL, arguments: arguments, stdin: nil, timeout: timeout)
    }

    /// Runs a command and decodes its stdout as JSON.
    public func decode<T: Decodable>(_ type: T.Type, _ arguments: [String]) async throws -> T {
        let data = try await run(arguments)
        return try Self.decode(type, from: data, arguments: arguments)
    }

    /// Streams a command's combined output line by line.
    public func lines(_ arguments: [String]) -> AsyncThrowingStream<String, Error> {
        runner.lines(executableURL, arguments: arguments)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, arguments: [String]) throws -> T {
        // Some commands print nothing at all for an empty list.
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = trimmed.isEmpty ? Data("[]".utf8) : Data(trimmed.utf8)
        do {
            return try JSON.decoder().decode(type, from: payload)
        } catch {
            throw CLIError.decoding(arguments: arguments, message: String(describing: error))
        }
    }

    static func failure(_ arguments: [String], _ result: CommandResult) -> CLIError {
        let stderr = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = stderr.isEmpty ? result.stdoutString : stderr
        let lowered = message.lowercased()
        if lowered.contains("xpc connection error") || lowered.contains("apiserver is not running")
            || lowered.contains("connection invalid") {
            return .engineNotRunning
        }
        return .failed(arguments: arguments, exitCode: result.exitCode, message: message)
    }
}
