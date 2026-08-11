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

    package static func capture(
        _ launchPath: String,
        arguments: [String]
    ) throws -> ProcessExecutionResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            try? stdout.fileHandleForReading.close()
            try? stdout.fileHandleForWriting.close()
            try? stderr.fileHandleForReading.close()
            try? stderr.fileHandleForWriting.close()
            throw error
        }

        let stdoutDrain = ProcessPipeDrain(handle: stdout.fileHandleForReading)
        let stderrDrain = ProcessPipeDrain(handle: stderr.fileHandleForReading)
        // Pipe buffers are bounded, so both streams must drain before waiting for process exit.
        stdoutDrain.start()
        stderrDrain.start()
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()

        process.waitUntilExit()

        let stdoutResult = stdoutDrain.waitForResult()
        let stderrResult = stderrDrain.waitForResult()
        let out = try stdoutResult.get()
        let err = try stderrResult.get()

        return ProcessExecutionResult(
            standardOutput: out,
            standardError: err,
            terminationStatus: process.terminationStatus
        )
    }
}

/// Owns one reader task and publishes its result through a group-and-lock boundary.
private final class ProcessPipeDrain: @unchecked Sendable {
    private static let queue = DispatchQueue(
        label: "dev.glidex.process-pipe-drain",
        qos: .utility,
        attributes: .concurrent
    )

    private let handle: FileHandle
    private let completion = DispatchGroup()
    private let lock = NSLock()
    private var result: Result<Data, any Error>?

    init(handle: FileHandle) {
        self.handle = handle
    }

    func start() {
        completion.enter()
        Self.queue.async { [self] in
            let completedResult = Result { try handle.readToEnd() ?? Data() }
            try? handle.close()

            lock.lock()
            result = completedResult
            lock.unlock()
            completion.leave()
        }
    }

    func waitForResult() -> Result<Data, any Error> {
        completion.wait()
        lock.lock()
        defer { lock.unlock() }
        guard let result else {
            preconditionFailure("pipe drain completed without a result")
        }
        return result
    }
}
