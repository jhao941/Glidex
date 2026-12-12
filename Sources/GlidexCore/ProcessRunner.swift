import Darwin
import Foundation

package struct ProcessExecutionResult: Sendable {
    package let standardOutput: Data
    package let standardError: Data
    package let terminationStatus: Int32
}

package enum ProcessRunner {
    @discardableResult
    static func run(_ launchPath: String, arguments: [String]) throws -> Data {
        let result = try capture(launchPath, arguments: arguments)

        guard result.terminationStatus == 0 else {
            let errorData = result.standardError.isEmpty
                ? result.standardOutput
                : result.standardError
            let text = String(data: errorData, encoding: .utf8) ?? "unknown failure"
            throw GlidexError.commandFailed("\(launchPath) \(arguments.joined(separator: " ")) failed: \(text)")
        }
        return result.standardOutput
    }

    /// Runs a command to completion entirely on the calling thread.
    ///
    /// Foundation's `Process` learns about a child's exit through the shared thread pool, so
    /// it never returns when every pool thread is itself waiting for a child. Spawning,
    /// draining, and reaping here keeps the wait independent of any other thread.
    package static func capture(
        _ launchPath: String,
        arguments: [String]
    ) throws -> ProcessExecutionResult {
        let stdout = try SpawnPipe()
        let stderr = try SpawnPipe()
        let pid = try spawn(launchPath, arguments: arguments, stdout: stdout, stderr: stderr)
        // The child holds its own copies. Keeping these open would hide end-of-file.
        stdout.closeWriteEnd()
        stderr.closeWriteEnd()

        // Reap the child even if reading fails. Closing the read ends first keeps a child
        // that is still writing from blocking forever on a full pipe.
        let output = Result { try drain(stdout.readEnd, stderr.readEnd) }
        stdout.closeReadEnd()
        stderr.closeReadEnd()
        let terminationStatus = try waitForExit(of: pid)
        let (standardOutput, standardError) = try output.get()

        return ProcessExecutionResult(
            standardOutput: standardOutput,
            standardError: standardError,
            terminationStatus: terminationStatus
        )
    }

    private static func spawn(
        _ launchPath: String,
        arguments: [String],
        stdout: SpawnPipe,
        stderr: SpawnPipe
    ) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawn_file_actions_addinherit_np(&actions, STDIN_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, stdout.writeEnd, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, stderr.writeEnd, STDERR_FILENO))

        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        // Pool threads block most signals, and a child would inherit that mask.
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        try check(posix_spawnattr_setsigmask(&attributes, &noSignals))
        try check(posix_spawnattr_setsigdefault(&attributes, &allSignals))
        // Close-on-exec by default keeps concurrent children from holding each other's pipes.
        try check(posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
        )))

        let argv = cStringArray([launchPath] + arguments)
        defer { argv.forEach { free($0) } }
        let environment = cStringArray(ProcessInfo.processInfo.environment.map { "\($0)=\($1)" })
        defer { environment.forEach { free($0) } }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, launchPath, &actions, &attributes, argv, environment)
        if status == ENOENT {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: launchPath])
        }
        try check(status)
        return pid
    }

    /// Pipe buffers are bounded, so both streams are read together: waiting for one to finish
    /// would block a child that is filling the other.
    private static func drain(_ stdout: Int32, _ stderr: Int32) throws -> (Data, Data) {
        var descriptors = [stdout, stderr].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        var collected = [Data(), Data()]
        var buffer = [UInt8](repeating: 0, count: 65_536)

        while descriptors.contains(where: { $0.fd >= 0 }) {
            if poll(&descriptors, nfds_t(descriptors.count), -1) < 0 {
                guard errno == EINTR else { throw currentPOSIXError() }
                continue
            }
            for index in descriptors.indices where descriptors[index].fd >= 0 && descriptors[index].revents != 0 {
                let count = read(descriptors[index].fd, &buffer, buffer.count)
                if count > 0 {
                    collected[index].append(contentsOf: buffer[..<count])
                } else if count == 0 {
                    descriptors[index].fd = -1 // poll ignores negative descriptors.
                } else if errno != EINTR {
                    throw currentPOSIXError()
                }
            }
        }
        return (collected[0], collected[1])
    }

    /// Returns the exit code, or the signal number for a child that was killed.
    private static func waitForExit(of pid: pid_t) throws -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            guard errno == EINTR else { throw currentPOSIXError() }
        }
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
    }

    /// The null-terminated form `posix_spawn` takes. The caller frees the elements.
    private static func cStringArray(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { strdup($0) } + [nil]
    }

    private static func check(_ status: Int32) throws {
        guard status == 0 else { throw posixError(status) }
    }

    fileprivate static func currentPOSIXError() -> NSError {
        posixError(errno)
    }

    private static func posixError(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}

/// A pipe whose descriptors are closed exactly once, at the latest when it is released.
private final class SpawnPipe {
    private(set) var readEnd: Int32
    private(set) var writeEnd: Int32

    init() throws {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw ProcessRunner.currentPOSIXError() }
        readEnd = ends[0]
        writeEnd = ends[1]
        // Also keep these out of children started elsewhere in the process.
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
    }

    deinit {
        closeReadEnd()
        closeWriteEnd()
    }

    func closeReadEnd() {
        if readEnd >= 0 { close(readEnd) }
        readEnd = -1
    }

    func closeWriteEnd() {
        if writeEnd >= 0 { close(writeEnd) }
        writeEnd = -1
    }
}
