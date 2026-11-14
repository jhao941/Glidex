import Testing
@testable import GlidexCore

@Suite("Simulator runtime support")
struct SimulatorRuntimeSupportTests {
    @Test(
        "runtimes before iOS 27 are supported and iOS 27 or later are not",
        arguments: [
            ("com.apple.CoreSimulator.SimRuntime.iOS-26-5", true),
            ("com.apple.CoreSimulator.SimRuntime.iOS-18-0", true),
            ("com.apple.CoreSimulator.SimRuntime.iOS-9-3", true),
            ("iOS 26.5", true),
            ("com.apple.CoreSimulator.SimRuntime.iOS-27-0", false),
            ("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", false),
            ("com.apple.CoreSimulator.SimRuntime.iOS-28-1", false),
            ("iOS 27.2", false),
        ]
    )
    func supportFollowsMajorVersion(runtime: String, supported: Bool) {
        #expect(SimulatorRuntimeSupport.isSupported(runtime: runtime) == supported)
    }

    @Test("a runtime whose version cannot be read is attempted rather than refused")
    func unreadableRuntimeIsSupported() {
        #expect(SimulatorRuntimeSupport.majorVersion(ofRuntime: "unknown") == nil)
        #expect(SimulatorRuntimeSupport.isSupported(runtime: "unknown"))
        #expect(SimulatorRuntimeSupport.isSupported(runtime: ""))
    }

    @Test("the device model suffix of a runtime identifier is not mistaken for the version")
    func majorVersionIgnoresDeviceSuffix() {
        #expect(
            SimulatorRuntimeSupport.majorVersion(
                ofRuntime: "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"
            ) == 27
        )
        #expect(SimulatorRuntimeSupport.displayVersion(ofRuntime: "com.apple.CoreSimulator.SimRuntime.iOS-27-2") == "iOS 27")
    }
}
