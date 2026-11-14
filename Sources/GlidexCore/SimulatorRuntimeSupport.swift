import Foundation

/// Glidex serves Simulator runtimes older than iOS 27. Newer runtimes are declined up
/// front so the user sees a clear status instead of touches that go nowhere useful.
public enum SimulatorRuntimeSupport {
    public static let firstUnsupportedMajorVersion = 27

    /// Reads the major version from a CoreSimulator runtime identifier such as
    /// `com.apple.CoreSimulator.SimRuntime.iOS-26-5` or a display name such as `iOS 27.2`.
    public static func majorVersion(ofRuntime runtime: String) -> Int? {
        guard let range = runtime.range(
            of: #"iOS[\s-]*(\d+)"#,
            options: [.regularExpression, .caseInsensitive]
        ) else { return nil }
        let digits = runtime[range].drop { !$0.isNumber }
        return Int(digits)
    }

    /// A runtime whose version cannot be read is treated as supported: refusing a
    /// Simulator that would have worked is worse than attempting one that will not.
    public static func isSupported(runtime: String) -> Bool {
        guard let major = majorVersion(ofRuntime: runtime) else { return true }
        return major < firstUnsupportedMajorVersion
    }

    public static func displayVersion(ofRuntime runtime: String) -> String {
        majorVersion(ofRuntime: runtime).map { "iOS \($0)" } ?? runtime
    }
}

public extension BootedSimulatorRecord {
    var hasSupportedRuntime: Bool {
        SimulatorRuntimeSupport.isSupported(runtime: runtime)
    }
}
