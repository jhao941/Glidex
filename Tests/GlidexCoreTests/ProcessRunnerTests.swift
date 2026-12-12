import Foundation
import Testing
@testable import GlidexCore

@Suite("Process runner", .serialized)
struct ProcessRunnerTests {
    @Test("drains stdout and stderr beyond pipe capacity")
    func drainsLargeOutputFromBothStreams() throws {
        let byteCount = 1_048_576
        let script = """
        # Killing the watchdog below makes the shell report the terminated job on its
        # own stderr, which would land in the stream under assertion. Move the payload
        # to a duplicate descriptor so fd 2 carries nothing but shell noise.
        exec 3>&2
        exec 2>/dev/null
        /usr/bin/yes O | /usr/bin/head -c \(byteCount) &
        stdout_pid=$!
        /usr/bin/yes E | /usr/bin/head -c \(byteCount) >&3 &
        stderr_pid=$!
        # The watchdog fails a deadlocked drain instead of hanging the suite forever, so
        # it outlives the payload. Close fd 3 in it, or its sleep holds the stderr pipe
        # open and every run waits out the full timeout.
        (
            /bin/sleep 5
            /bin/kill -TERM "$stdout_pid" "$stderr_pid" "$$" 2>/dev/null
        ) >/dev/null 2>&1 3>&- &
        watchdog_pid=$!
        wait "$stdout_pid"
        stdout_status=$?
        wait "$stderr_pid"
        stderr_status=$?
        /bin/kill "$watchdog_pid" 2>/dev/null || true
        wait "$watchdog_pid" 2>/dev/null || true
        test "$stdout_status" -eq 0 && test "$stderr_status" -eq 0
        """

        let result = try ProcessRunner.capture("/bin/sh", arguments: ["-c", script])

        #expect(result.terminationStatus == 0)
        #expect(result.standardOutput.count == byteCount)
        #expect(result.standardOutput.prefix(2) == Data("O\n".utf8))
        #expect(result.standardError.count == byteCount)
        #expect(result.standardError.prefix(2) == Data("E\n".utf8))
    }

    @Test("collects EOF from a process with no output")
    func handlesEmptyOutput() throws {
        let result = try ProcessRunner.capture("/usr/bin/true", arguments: [])

        #expect(result.terminationStatus == 0)
        #expect(result.standardOutput.isEmpty)
        #expect(result.standardError.isEmpty)
    }

    @Test("returns stdout when a successful command also writes stderr")
    func successfulCommandReturnsStandardOutput() throws {
        let stdout = try ProcessRunner.run(
            "/bin/sh",
            arguments: ["-c", "printf process-output; printf process-warning >&2"]
        )

        #expect(stdout == Data("process-output".utf8))
    }

    @Test("commands finish while every concurrency pool thread is waiting on one", .timeLimit(.minutes(1)))
    func finishesWithSaturatedThreadPool() async throws {
        // Foundation's Process deadlocked here, which hung CI on its few-core machines.
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let finished = try await withThrowingTaskGroup(of: Int32.self) { group in
            for _ in 0..<count {
                group.addTask {
                    try ProcessRunner.capture("/bin/sh", arguments: ["-c", "sleep 0.1; exit 7"])
                        .terminationStatus
                }
            }
            return try await group.reduce(into: [Int32]()) { $0.append($1) }
        }

        #expect(finished == Array(repeating: 7, count: count))
    }

    @Test("a killed command reports its signal")
    func reportsTerminatingSignal() throws {
        let result = try ProcessRunner.capture("/bin/sh", arguments: ["-c", "kill -TERM $$"])

        #expect(result.terminationStatus == SIGTERM)
    }

    @Test("reports stderr when a command exits nonzero")
    func reportsStandardErrorForNonzeroExit() {
        let script = "printf ignored-output; printf process-runner-error >&2; exit 23"
        let error = commandFailure(script: script)

        #expect(error == "/bin/sh -c \(script) failed: process-runner-error")
    }

    @Test("falls back to stdout when a failed command has no stderr")
    func reportsStandardOutputForNonzeroExitWithoutStandardError() {
        let script = "printf process-runner-output; exit 42"
        let error = commandFailure(script: script)

        #expect(error == "/bin/sh -c \(script) failed: process-runner-output")
    }

    @Test("propagates executable launch failures")
    func reportsLaunchFailure() {
        let missingExecutable = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlidexMissingProcess-\(UUID().uuidString)")

        do {
            _ = try ProcessRunner.run(missingExecutable.path, arguments: [])
            Issue.record("expected the missing executable to fail to launch")
        } catch {
            let cocoaError = error as NSError
            #expect(cocoaError.domain == NSCocoaErrorDomain)
            #expect(cocoaError.code == CocoaError.fileNoSuchFile.rawValue)
        }
    }

    private func commandFailure(script: String) -> String {
        do {
            _ = try ProcessRunner.run("/bin/sh", arguments: ["-c", script])
            Issue.record("expected command to exit nonzero")
            return ""
        } catch {
            return String(describing: error)
        }
    }
}
