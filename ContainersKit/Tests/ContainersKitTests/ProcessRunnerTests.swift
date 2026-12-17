import Foundation
import Testing
@testable import ContainersKit

@Suite struct ProcessRunnerTests {
    let sh = URL(fileURLWithPath: "/bin/sh")

    @Test func capturesOutputAndExitCode() async throws {
        let result = try await ProcessRunner().run(sh, arguments: ["-c", "echo out; echo err >&2; exit 3"], stdin: nil)
        #expect(result.exitCode == 3)
        #expect(result.stdoutString == "out\n")
        #expect(result.stderrString == "err\n")
    }

    @Test func handlesLargeOutputOnBothPipes() async throws {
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
