import Testing
@testable import GlidexCapture
@testable import GlidexCore

@Suite("Capture automation boundary policy")
struct CaptureAutomationBoundaryPolicyTests {
    @Test("initial attachment does not cancel automation")
    func initialAttachment() {
        #expect(!CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: nil,
            to: makeTarget()
        ))
    }

    @Test("the same device and point size preserve automation")
    func sameIdentity() {
        let current = makeTarget()

        #expect(!CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: current,
            to: current
        ))
    }

    @Test("UDID comparison is case insensitive")
    func caseInsensitiveUDID() {
        #expect(!CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: makeTarget(udid: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"),
            to: makeTarget(udid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        ))
    }

    @Test("an orientation change cancels automation")
    func orientationChange() {
        #expect(CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: makeTarget(pointSize: SimulatorPointSize(width: 402, height: 874)),
            to: makeTarget(pointSize: SimulatorPointSize(width: 874, height: 402))
        ))
    }

    @Test("a device change cancels automation")
    func deviceChange() {
        #expect(CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: makeTarget(udid: "device-a"),
            to: makeTarget(udid: "device-b")
        ))
    }

    @Test("non-identity target metadata does not cancel automation")
    func metadataChange() {
        #expect(!CaptureAutomationBoundaryPolicy.requiresCancellation(
            from: makeTarget(
                name: "iPhone",
                runtime: "iOS 27.0",
                deviceType: "iPhone"
            ),
            to: makeTarget(
                name: "Renamed Simulator",
                runtime: "iOS 27.1",
                deviceType: "Different metadata"
            )
        ))
    }

    private func makeTarget(
        name: String = "iPhone",
        udid: String = "test-device",
        runtime: String = "iOS 27.0",
        deviceType: String = "iPhone",
        pointSize: SimulatorPointSize = SimulatorPointSize(width: 402, height: 874)
    ) -> SimulatorTarget {
        SimulatorTarget(
            name: name,
            udid: udid,
            runtime: runtime,
            deviceType: deviceType,
            pointSize: pointSize
        )
    }
}
