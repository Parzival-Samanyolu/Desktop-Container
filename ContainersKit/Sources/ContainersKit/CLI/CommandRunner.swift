import Foundation

/// The captured result of a finished process.
public struct CommandResult: Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrString: String { String(decoding: stderr, as: UTF8.self) }
}

/// Runs external programs. Abstracted so services can be tested with canned output.
public protocol CommandRunning: Sendable {
    /// Runs a program to completion and captures its output. Never throws for a nonzero exit code.
    func run(_ executable: URL, arguments: [String], stdin: Data?) async throws -> CommandResult

    /// Runs a program and yields its stdout and stderr line by line as they arrive.
    /// The stream finishes when the program exits; it throws `CLIError.failed` on a nonzero exit.
    /// Cancelling the consuming task terminates the program.
    func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error>
}

/// `CommandRunning` backed by Foundation's `Process`.
public struct ProcessRunner: CommandRunning {
    /// Extra environment merged over the current process environment.
    public var environment: [String: String]

    public init(environment: [String: String] = [:]) {
        self.environment = environment
    }

    private func makeProcess(_ executable: URL, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        // GUI apps start with a minimal PATH. Make sure the usual tool locations are present.
        let extraPath = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = [env["PATH"], extraPath].compactMap { $0 }.joined(separator: ":")
        // Never let the CLI emit ANSI colors or progress bars into captured output.
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        for (key, value) in environment { env[key] = value }
        process.environment = env
        return process
    }

    public func run(_ executable: URL, arguments: [String], stdin: Data?) async throws -> CommandResult {
        let box = ProcessBox(makeProcess(executable, arguments))
        let outPipe = Pipe()
        let errPipe = Pipe()
        box.process.standardOutput = outPipe
        box.process.standardError = errPipe
        let inPipe: Pipe? = stdin == nil ? nil : Pipe()
        if let inPipe {
            box.process.standardInput = inPipe
        } else {
            box.process.standardInput = FileHandle.nullDevice
        }

        return try await withTaskCancellationHandler {
            do {
                try box.process.run()
            } catch {
                throw CLIError.launchFailed(executable: executable.path, underlying: error.localizedDescription)
            }
            if let inPipe, let stdin {
                let handle = inPipe.fileHandleForWriting
                DispatchQueue.global(qos: .userInitiated).async {
                    try? handle.write(contentsOf: stdin)
                    try? handle.close()
                }
            }
            // Read both pipes concurrently so a full stderr buffer can't deadlock stdout.
            async let out = Self.readToEnd(outPipe.fileHandleForReading)
            async let err = Self.readToEnd(errPipe.fileHandleForReading)
            let (stdoutData, stderrData) = await (out, err)
            let status = await Self.waitForExit(box)
            try Task.checkCancellation()
            return CommandResult(exitCode: status, stdout: stdoutData, stderr: stderrData)
        } onCancel: {
            box.terminate()
        }
    }

    public func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        let box = ProcessBox(makeProcess(executable, arguments))
        return AsyncThrowingStream { continuation in
            let pipe = Pipe()
            box.process.standardOutput = pipe
            box.process.standardError = pipe
            box.process.standardInput = FileHandle.nullDevice
            let splitter = LineSplitter()

            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                for line in splitter.append(data) {
                    continuation.yield(line)
                }
            }
            box.process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                // Drain anything still buffered.
                let rest = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                for line in splitter.append(rest) { continuation.yield(line) }
                if let last = splitter.flush() { continuation.yield(last) }
                let status = process.terminationStatus
                if status == 0 || box.wasTerminatedByUs {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: CLIError.failed(
                        arguments: arguments, exitCode: status, message: splitter.lastLines.joined(separator: "\n")))
                }
            }
            continuation.onTermination = { _ in box.terminate() }
            do {
                try box.process.run()
            } catch {
                continuation.finish(throwing: CLIError.launchFailed(
                    executable: executable.path, underlying: error.localizedDescription))
            }
        }
    }

    private static func readToEnd(_ handle: FileHandle) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = (try? handle.readToEnd()) ?? Data()
                continuation.resume(returning: data)
            }
        }
    }

    private static func waitForExit(_ box: ProcessBox) async -> Int32 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                box.process.waitUntilExit()
                continuation.resume(returning: box.process.terminationStatus)
            }
        }
    }
}

/// `Process` is not `Sendable`; this box lets cancellation handlers reach it.
final class ProcessBox: @unchecked Sendable {
    let process: Process
    private let lock = NSLock()
    private var _terminatedByUs = false

    init(_ process: Process) { self.process = process }

    var wasTerminatedByUs: Bool {
        lock.lock(); defer { lock.unlock() }
        return _terminatedByUs
    }

    func terminate() {
        lock.lock()
        _terminatedByUs = true
        lock.unlock()
        if process.isRunning { process.terminate() }
    }
}

/// Splits a byte stream into UTF-8 lines. Keeps the last few lines for error messages.
final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var recent: [String] = []

    var lastLines: [String] {
        lock.lock(); defer { lock.unlock() }
        return recent
    }

    func append(_ data: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            var line = String(decoding: lineData, as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            lines.append(line)
        }
        remember(lines)
        return lines
    }

    func flush() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard !buffer.isEmpty else { return nil }
        let line = String(decoding: buffer, as: UTF8.self)
        buffer.removeAll()
        remember([line])
        return line
    }

    private func remember(_ lines: [String]) {
        recent.append(contentsOf: lines)
        if recent.count > 5 { recent.removeFirst(recent.count - 5) }
    }
}
