import AppKit
import Darwin

/// LaunchServices can expose a running host with processIdentifier == -1.
/// Recover only processes whose executable matches the known application's bundle.
enum DisplayHostProcessResolver {
    static func processIDs(for application: NSRunningApplication) -> [pid_t] {
        resolve(
            reportedPID: application.processIdentifier,
            executableURL: application.executableURL ?? application.bundleURL.flatMap { Bundle(url: $0)?.executableURL },
            candidates: allProcessIDs,
            executablePath: executablePath
        )
    }

    static func resolve(
        reportedPID: pid_t,
        executableURL: URL?,
        candidates: () -> [pid_t],
        executablePath: (pid_t) -> String?
    ) -> [pid_t] {
        if reportedPID > 0 { return [reportedPID] }
        guard let executableURL else { return [] }
        let expected = executableURL.resolvingSymlinksInPath().standardizedFileURL.path
        return Array(Set(candidates().filter { pid in
            guard pid > 0, let path = executablePath(pid) else { return false }
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path == expected
        })).sorted()
    }

    private static func allProcessIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 128)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let actual = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, bytes) }
        guard actual > 0 else { return [] }
        return Array(pids.prefix(min(Int(actual), pids.count)))
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let size = UInt32(buffer.count)
        guard proc_pidpath(pid, &buffer, size) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
