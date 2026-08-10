import CoreGraphics
import Foundation
import Testing
@testable import GlidexCore

@Suite("Simulator screen size fallback")
struct SimulatorScreenSizeFallbackTests {
    @Test("known device type identifiers map to exact fallback sizes")
    func exactDeviceTypeFallbacks() {
        let cases = [
            fallbackCase("iPhone-17-Pro-Max", expected: CGSize(width: 440, height: 956)),
            fallbackCase("iPhone-16-Pro-Max", expected: CGSize(width: 440, height: 956)),
            fallbackCase("iPhone-17-Pro", expected: CGSize(width: 402, height: 874)),
            fallbackCase("iPhone-16-Pro", expected: CGSize(width: 402, height: 874)),
            fallbackCase("iPhone-17", expected: CGSize(width: 393, height: 852)),
            fallbackCase("iPhone-16", expected: CGSize(width: 393, height: 852)),
            fallbackCase("iPhone-12-mini", expected: CGSize(width: 375, height: 812)),
            fallbackCase("unknown", expected: CGSize(width: 393, height: 852)),
            fallbackCase("", expected: CGSize(width: 393, height: 852)),
            fallbackCase("iPhone-17-Pro-Max-Experimental", expected: CGSize(width: 393, height: 852)),
        ]

        for testCase in cases {
            let pointSize = SimulatorScreenSizeFallback.pointSize(
                forDeviceTypeIdentifier: testCase.deviceType
            )
            #expect(pointSize == testCase.expected)
        }
    }

    @Test("bare model tokens use the same exact mapping")
    func bareModelToken() {
        #expect(SimulatorScreenSizeFallback.pointSize(
            forDeviceTypeIdentifier: "iPhone-17-Pro-Max"
        ) == CGSize(width: 440, height: 956))
    }

    @Test("an explicit screen size takes precedence over the device type fallback")
    func explicitScreenSizeWins() {
        let backend = makeBackend()
        let explicitSize = CGSize(width: 430, height: 932)
        let metrics = backend.resolveScreenMetrics(
            for: DeviceWithoutScreenMetrics(),
            fallback: makeSimulatorRecord(
                deviceType: namespaced("iPhone-17-Pro-Max"),
                screenSize: explicitSize
            )
        )

        #expect(metrics.pointSize == explicitSize)
        #expect(metrics.scale == 1)
    }
}

private struct FallbackCase {
    let deviceType: String
    let expected: CGSize
}

private func fallbackCase(_ model: String, expected: CGSize) -> FallbackCase {
    FallbackCase(
        deviceType: model.isEmpty || model == "unknown" ? model : namespaced(model),
        expected: expected
    )
}

private func namespaced(_ model: String) -> String {
    "com.apple.CoreSimulator.SimDeviceType.\(model)"
}

private func makeBackend() -> IndigoHIDBackend {
    let logger = Logger()
    let loader = PrivateFrameworkLoader(logger: logger)
    return IndigoHIDBackend(
        logger: logger,
        simulatorKit: SimulatorKitLoader(logger: logger, loader: loader)
    )
}

private func makeSimulatorRecord(deviceType: String, screenSize: CGSize?) -> BootedSimulatorRecord {
    BootedSimulatorRecord(
        name: "Test Simulator",
        udid: "00000000-0000-0000-0000-000000000000",
        runtime: "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
        deviceType: deviceType,
        screenSize: screenSize,
        nativeResolution: nil,
        scale: nil,
        dataPath: nil,
        source: "test"
    )
}

private final class DeviceWithoutScreenMetrics: NSObject {
    @objc dynamic var deviceType: AnyObject? { nil }
}
