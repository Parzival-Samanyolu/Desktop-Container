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

    /// Like `run(_:arguments:stdin:)`, but stops the program and throws `CLIError.timedOut`
    /// if it runs longer than `timeout`.
    func run(_ executable: URL, arguments: [String], stdin: Data?, timeout: Duration?) async throws -> CommandResult

    /// Runs a program and yields its stdout and stderr line by line as they arrive.
    /// The stream finishes when the program exits; it throws `CLIError.failed` on a nonzero exit.
    /// Cancelling the consuming task terminates the program.
    func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error>
}

extension CommandRunning {
    public func run(_ executable: URL, arguments: [String], stdin: Data?, timeout: Duration?) async throws -> CommandResult {
        try await run(executable, arguments: arguments, stdin: stdin)
    }
}

/// `CommandRunning` backed by Foundation's `Process`.
public struct ProcessRunner: CommandRunning {
    /// Extra environment merged over the current process environment.
    public var environment: [String: String]
    /// The longest a command may run when the caller gives no timeout.
    public var defaultTimeout: Duration

    /// How long to keep reading output after the program exits. A program can hand its
    /// output pipe to a helper that outlives it, so the pipe may never close; the result
    /// must not wait for that.
    /// After the program exits, output still arriving is read until the pipes close, or until
    /// nothing new has arrived for this long. A helper the program started may hold the pipes open.
    static let drainGrace: Duration = .milliseconds(250)
    /// The longest output is read after the program exits.
    static let maxDrain: Duration = .seconds(5)

    public init(environment: [String: String] = [:], defaultTimeout: Duration = .seconds(60)) {
        self.environment = environment
        self.defaultTimeout = defaultTimeout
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
        try await run(executable, arguments: arguments, stdin: stdin, timeout: defaultTimeout)
    }

    public func run(_ executable: URL, arguments: [String], stdin: Data?, timeout: Duration?) async throws -> CommandResult {
        let box = ProcessBox(makeProcess(executable, arguments))
        let collector = OutputCollector()
        let outPipe = Pipe()
        let errPipe = Pipe()
        box.process.standardOutput = outPipe
        box.process.standardError = errPipe
        let inPipe: Pipe? = stdin == nil ? nil : Pipe()
        box.process.standardInput = inPipe ?? FileHandle.nullDevice

        let drain = DrainTracker(streams: 2)
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                drain.closed()
            } else {
                collector.append(data, stream: .stdout)
                drain.activity()
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                drain.closed()
            } else {
                collector.append(data, stream: .stderr)
                drain.activity()
            }
        }
        box.process.terminationHandler = { process in
            collector.exited(process.terminationStatus)
            drain.processExited {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                collector.finish()
            }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandResult, Error>) in
                collector.onComplete(continuation)
                do {
                    try box.process.run()
                } catch {
                    collector.fail(CLIError.launchFailed(executable: executable.path, underlying: error.localizedDescription))
                    return
                }
                if let inPipe, let stdin {
                    let handle = inPipe.fileHandleForWriting
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? handle.write(contentsOf: stdin)
                        try? handle.close()
                    }
                }
                if let timeout {
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.seconds(timeout)) {
                        if collector.fail(CLIError.timedOut(arguments: arguments, seconds: Int(timeout.components.seconds))) {
                            box.terminate()
                        }
                    }
                }
            }
        } onCancel: {
            if collector.fail(CancellationError()) { box.terminate() }
        }
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    public func lines(_ executable: URL, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        let box = ProcessBox(makeProcess(executable, arguments))
        return AsyncThrowingStream { continuation in
            let pipe = Pipe()
            box.process.standardOutput = pipe
            box.process.standardError = pipe
            box.process.standardInput = FileHandle.nullDevice
            let splitter = LineSplitter()
            let drain = DrainTracker(streams: 1)

            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    drain.closed()
                    return
                }
                for line in splitter.append(data) {
                    continuation.yield(line)
                }
                drain.activity()
            }
            box.process.terminationHandler = { process in
                let status = process.terminationStatus
                drain.processExited {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    if let last = splitter.flush() { continuation.yield(last) }
                    if status == 0 || box.wasTerminatedByUs {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: CLIError.failed(
                            arguments: arguments, exitCode: status, message: splitter.lastLines.joined(separator: "\n")))
                    }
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
}

/// Decides when a finished program's output has been read: when every pipe has closed, or
/// when nothing has arrived for `drainGrace`, or after `maxDrain` at most.
final class DrainTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var openStreams: Int
    private var lastActivity = DispatchTime.now()
    private var exitedAt: DispatchTime?
    private var onDrained: (@Sendable () -> Void)?
    private var fired = false

    init(streams: Int) { openStreams = streams }

    func activity() {
        lock.withLock { lastActivity = .now() }
    }

    func closed() {
        lock.lock()
        openStreams -= 1
        let ready = openStreams <= 0 && exitedAt != nil
        lock.unlock()
        if ready { fire() }
    }

    func processExited(then action: @escaping @Sendable () -> Void) {
        lock.lock()
        onDrained = action
        exitedAt = .now()
        lastActivity = .now()
        let ready = openStreams <= 0
        lock.unlock()
        if ready { fire() } else { scheduleCheck() }
    }

    private func scheduleCheck() {
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
            lock.lock()
            let now = DispatchTime.now().uptimeNanoseconds
            let idle = now - lastActivity.uptimeNanoseconds
            let sinceExit = now - (exitedAt?.uptimeNanoseconds ?? now)
            let done = fired
            lock.unlock()
            if done { return }
            if idle >= Self.nanoseconds(ProcessRunner.drainGrace) || sinceExit >= Self.nanoseconds(ProcessRunner.maxDrain) {
                fire()
            } else {
                scheduleCheck()
            }
        }
    }

    private func fire() {
        lock.lock()
        guard !fired, let action = onDrained else { lock.unlock(); return }
        fired = true
        lock.unlock()
        action()
    }

    private static func nanoseconds(_ duration: Duration) -> UInt64 {
        UInt64(ProcessRunner.seconds(duration) * 1e9)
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

/// Collects a process's output and completes exactly once: with the result after the
/// program exits (plus a short drain), or with an error on timeout, cancellation or launch failure.
final class OutputCollector: @unchecked Sendable {
    enum Stream { case stdout, stderr }

    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()
    private var exitCode: Int32?
    private var continuation: CheckedContinuation<CommandResult, Error>?
    private var pendingError: Error?
    private var finished = false
    private var completed = false

    func onComplete(_ continuation: CheckedContinuation<CommandResult, Error>) {
        lock.lock()
        if completed {
            lock.unlock()
            continuation.resume(throwing: pendingError ?? CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
        resumeIfReady()
    }

    func append(_ data: Data, stream: Stream) {
        guard !data.isEmpty else { return }
        lock.withLock {
            switch stream {
            case .stdout: stdout.append(data)
            case .stderr: stderr.append(data)
            }
        }
    }

    func exited(_ status: Int32) {
        lock.withLock { exitCode = status }
    }

    func finish() {
        lock.withLock { finished = true }
        resumeIfReady()
    }

    /// Completes with an error. Returns `false` if the result was already delivered.
    @discardableResult
    func fail(_ error: Error) -> Bool {
        lock.lock()
        guard !completed else { lock.unlock(); return false }
        completed = true
        pendingError = error
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
        return true
    }

    private func resumeIfReady() {
        lock.lock()
        guard !completed, finished, let exitCode, let continuation else { lock.unlock(); return }
        completed = true
        self.continuation = nil
        let result = CommandResult(exitCode: exitCode, stdout: stdout, stderr: stderr)
        lock.unlock()
        continuation.resume(returning: result)
    }
}
