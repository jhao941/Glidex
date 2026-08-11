import Testing
@testable import GlidexCore

@Suite("Simulator automation target")
struct SimulatorAutomationTargetTests {
    @Test("initial attachment has nothing to invalidate")
    func initialAttachment() {
        #expect(SimulatorAutomationTarget.canContinue(
            from: nil,
            to: makeTarget()
        ))
    }

    @Test("the same device and point size continue")
    func sameIdentity() {
        let current = makeTarget()

        #expect(SimulatorAutomationTarget.canContinue(
            from: current,
            to: current
        ))
    }

    @Test("UDID comparison is case insensitive")
    func caseInsensitiveUDID() {
        #expect(SimulatorAutomationTarget.canContinue(
            from: makeTarget(udid: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"),
            to: makeTarget(udid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        ))
        #expect("AAAA-bbbb".matchesSimulatorUDID("aaaa-BBBB"))
        #expect(!"AAAA-bbbb".matchesSimulatorUDID("aaaa-bbbc"))
    }

    @Test("an orientation change cannot continue")
    func orientationChange() {
        #expect(!SimulatorAutomationTarget.canContinue(
            from: makeTarget(pointSize: SimulatorPointSize(width: 402, height: 874)),
            to: makeTarget(pointSize: SimulatorPointSize(width: 874, height: 402))
        ))
    }

    @Test("a device change cannot continue")
    func deviceChange() {
        #expect(!SimulatorAutomationTarget.canContinue(
            from: makeTarget(udid: "device-a"),
            to: makeTarget(udid: "device-b")
        ))
    }

    @Test("non-identity target metadata continues")
    func metadataChange() {
        #expect(SimulatorAutomationTarget.canContinue(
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
