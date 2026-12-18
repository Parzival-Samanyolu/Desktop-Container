import Foundation
import Testing
@testable import ContainersKit

#if os(macOS)
private let isMacOS = true
#else
private let isMacOS = false
#endif

@Suite struct ProcessRunnerTests {
    let sh = URL(fileURLWithPath: "/bin/sh")

    @Test func capturesOutputAndExitCode() async throws {
        let result = try await ProcessRunner().run(sh, arguments: ["-c", "echo out; echo err >&2; exit 3"], stdin: nil)
        #expect(result.exitCode == 3)
        #expect(result.stdoutString == "out\n")
        #expect(result.stderrString == "err\n")
    }

    // Linux Foundation never reports end-of-file to a readability handler, so this only
    // holds on macOS, where the app runs. CI runs it there.
    @Test(.enabled(if: isMacOS)) func handlesLargeOutputOnBothPipes() async throws {
        // More than a pipe buffer on each stream, which deadlocks a naive implementation.
        let script = "head -c 300000 /dev/zero | tr '\\0' a; head -c 300000 /dev/zero | tr '\\0' b >&2"
        let result = try await ProcessRunner().run(sh, arguments: ["-c", script], stdin: nil)
        #expect(result.stdout.count == 300_000)
        #expect(result.stderr.count == 300_000)
    }

    @Test func passesStdin() async throws {
        let result = try await ProcessRunner().run(sh, arguments: ["-c", "cat"], stdin: Data("hello".utf8))
        #expect(result.stdoutString == "hello")
    }

    @Test func streamsLines() async throws {
        var lines: [String] = []
        for try await line in ProcessRunner().lines(sh, arguments: ["-c", "printf 'a\\nb\\r\\nc'"]) {
            lines.append(line)
        }
        #expect(lines == ["a", "b", "c"])
    }

    @Test func streamThrowsOnFailure() async throws {
        await #expect(throws: CLIError.self) {
            for try await _ in ProcessRunner().lines(self.sh, arguments: ["-c", "echo boom; exit 2"]) {}
        }
    }

    @Test func cancellingAStreamStopsTheProcess() async throws {
        let task = Task {
            var count = 0
            for try await _ in ProcessRunner().lines(sh, arguments: ["-c", "while true; do echo tick; sleep 0.05; done"]) {
                count += 1
                if count == 3 { break }
            }
            return count
        }
        #expect(try await task.value == 3)
    }

    @Test func missingExecutableThrows() async {
        await #expect(throws: CLIError.self) {
            _ = try await ProcessRunner().run(URL(fileURLWithPath: "/nonexistent/container"), arguments: [], stdin: nil)
        }
    }
}

@Suite struct ProcessRunnerExitTests {
    let sh = URL(fileURLWithPath: "/bin/sh")

    // The next two tests need macOS: on Linux, Foundation's Process only reports the exit
    // once the output pipe closes, so they can't pass there whatever the runner does.
    #if os(macOS)
    /// A command can hand its output pipe to a helper that outlives it (as `container run`
    /// can). The result must come when the command exits, not when the pipe closes.
    @Test func returnsWhenTheProgramExitsEvenIfAChildHoldsThePipe() async throws {
        let start = Date()
        let result = try await ProcessRunner().run(sh, arguments: ["-c", "echo hi; sleep 8 &"], stdin: nil)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(result.stdoutString == "hi\n")
        #expect(result.exitCode == 0)
    }

    @Test func streamFinishesWhenTheProgramExitsEvenIfAChildHoldsThePipe() async throws {
        let start = Date()
        var lines: [String] = []
        for try await line in ProcessRunner().lines(sh, arguments: ["-c", "echo one; echo two; sleep 8 &"]) {
            lines.append(line)
        }
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(lines == ["one", "two"])
    }
    #endif

    @Test func timesOut() async throws {
        let start = Date()
        await #expect(throws: CLIError.timedOut(arguments: ["-c", "sleep 10"], seconds: 1)) {
            _ = try await ProcessRunner().run(self.sh, arguments: ["-c", "sleep 10"], stdin: nil, timeout: .seconds(1))
        }
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test func cancellationStopsTheProgram() async throws {
        let start = Date()
        let task = Task { try await ProcessRunner().run(sh, arguments: ["-c", "sleep 10"], stdin: nil) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test func manyConcurrentRuns() async throws {
        try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<40 {
                group.addTask { try await ProcessRunner().run(sh, arguments: ["-c", "echo \(index)"], stdin: nil).stdoutString }
            }
            var count = 0
            for try await _ in group { count += 1 }
            #expect(count == 40)
        }
    }
}
