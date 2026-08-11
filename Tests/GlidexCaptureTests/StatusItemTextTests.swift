import CoreGraphics
import Testing
@testable import GlidexCapture
@testable import GlidexCore

@Suite("Status item text")
struct StatusItemTextTests {
    @Test("runtime status text preserves known and unknown details")
    func runtimeStatusText() {
        let cases: [(GlidexRuntimeStatus, String)] = [
            (.waiting("Looking for Simulator"), "Waiting — Looking for Simulator"),
            (.waiting("Third-party wait detail"), "Waiting — Third-party wait detail"),
            (.connecting, "Connecting"),
            (.active, "Active"),
            (.paused, "Paused"),
            (.error(.accessibilityPermission), "Error — Accessibility permission is required"),
            (.error(.simulatorNotRunning), "Error — Simulator is not running"),
            (.error(.ambiguousTarget), "Error — Multiple Simulator targets could not be matched"),
            (
                .error(.multitouchUnavailable("probe failed")),
                "Error — MultitouchSupport unavailable: probe failed"
            ),
            (.error(.hidInitialization("send failed")), "Error — HID backend failed: send failed"),
            (.error(.other("Untranslated backend detail")), "Error — Untranslated backend detail"),
        ]

        for (status, expected) in cases {
            #expect(StatusItemText.status(status) == expected)
        }
    }

    @Test("status description uses the complete status text")
    func statusDescription() {
        #expect(
            StatusItemText.statusDescription(.waiting("Looking for Simulator")) ==
                "Glidex: Waiting — Looking for Simulator"
        )
        #expect(
            StatusItemText.statusDescription(.error(.hidInitialization("send failed"))) ==
                "Glidex: Error — HID backend failed: send failed"
        )
    }

    @Test("semantic option anchor states map to stable localization keys")
    func optionAnchorText() {
        #expect(StatusItemText.optionAnchor(.unavailable) == "Unavailable")
        #expect(StatusItemText.optionAnchor(.pointerOutsideSimulator) == "Pointer outside Simulator")
        #expect(StatusItemText.optionAnchor(.activeAtPointer) == "Active at pointer")
    }

    @Test("all menu modes and border visibility values have explicit text")
    func menuValueText() {
        let modes: [(CaptureInputMode, String)] = [
            (.disabled, "Disabled"),
            (.navigate, "Navigate"),
            (.directTouch, "Direct Touch"),
            (.point, "Point"),
            (.edge, "Edge"),
        ]
        let borderVisibilities: [(BorderVisibility, String)] = [
            (.hidden, "Hidden"),
            (.subtle, "Subtle"),
            (.normal, "Normal"),
            (.strong, "Strong"),
        ]

        for (mode, expected) in modes {
            #expect(StatusItemText.mode(mode) == expected)
        }
        for (visibility, expected) in borderVisibilities {
            #expect(StatusItemText.borderVisibility(visibility) == expected)
        }
    }
}

@Suite("Status item render projection")
struct StatusItemRenderProjectionTests {
    @Test("fields that are not rendered do not invalidate the projection")
    func ignoresNonRenderedFields() {
        let snapshot = makeSnapshot()
        var changed = snapshot
        changed.isCalibrationMode = true
        changed.anchorIndicator = .fixed(SimulatorPoint(x: 10, y: 20))
        changed.activeTouches = [
            TouchContactPoint(identifier: 1, point: SimulatorPoint(x: 30, y: 40)),
        ]
        changed.target = SimulatorTarget(
            name: "iPhone",
            udid: "target-1",
            runtime: "different runtime",
            deviceType: "different device type",
            pointSize: SimulatorPointSize(width: 430, height: 932)
        )

        let originalRecord = makeSimulatorRecord()
        let changedRecord = BootedSimulatorRecord(
            name: originalRecord.name,
            udid: originalRecord.udid,
            runtime: originalRecord.runtime,
            deviceType: "different device type",
            screenSize: CGSize(width: 430, height: 932),
            nativeResolution: CGSize(width: 1290, height: 2796),
            scale: 3,
            dataPath: "/different/path",
            source: "different source"
        )

        #expect(
            makeProjection(snapshot: snapshot, simulators: [originalRecord]) ==
                makeProjection(snapshot: changed, simulators: [changedRecord])
        )
    }

    @Test("every field consumed by rendering invalidates the projection")
    func tracksRenderedFields() {
        let snapshot = makeSnapshot()
        let baseline = makeProjection(snapshot: snapshot)

        var statusChanged = snapshot
        statusChanged.status = .waiting("Looking for Simulator")

        var targetNameChanged = snapshot
        targetNameChanged.target = makeTarget(name: "iPad", udid: "target-1")

        var targetUDIDChanged = snapshot
        targetUDIDChanged.target = makeTarget(name: "iPhone", udid: "target-2")

        var preferencesChanged = snapshot
        preferencesChanged.preferences.showsActiveTouches.toggle()

        var anchorLockChanged = snapshot
        anchorLockChanged.anchorLockState = .locked

        var optionAnchorChanged = snapshot
        optionAnchorChanged.optionAnchorAvailability = .available(SimulatorPoint(x: 20, y: 30))

        let variants = [
            makeProjection(snapshot: statusChanged),
            makeProjection(snapshot: targetNameChanged),
            makeProjection(snapshot: targetUDIDChanged),
            makeProjection(snapshot: preferencesChanged),
            makeProjection(snapshot: anchorLockChanged),
            makeProjection(snapshot: optionAnchorChanged),
            makeProjection(snapshot: snapshot, automationState: .recording),
            makeProjection(snapshot: snapshot, simulators: [makeSimulatorRecord()]),
        ]

        for variant in variants {
            #expect(variant != baseline)
        }
    }

    private func makeProjection(
        snapshot: GlidexAppSnapshot,
        automationState: CaptureAutomationState = .idle(hasRecording: false),
        simulators: [BootedSimulatorRecord] = []
    ) -> StatusItemRenderProjection {
        StatusItemRenderProjection(
            snapshot: snapshot,
            automationState: automationState,
            availableSimulators: simulators
        )
    }

    private func makeSnapshot() -> GlidexAppSnapshot {
        GlidexAppSnapshot(
            status: .active,
            target: makeTarget(name: "iPhone", udid: "target-1"),
            optionAnchorAvailability: .outsideSimulator,
            anchorLockState: .unlocked
        )
    }

    private func makeTarget(name: String, udid: String) -> SimulatorTarget {
        SimulatorTarget(
            name: name,
            udid: udid,
            runtime: "iOS 27.0",
            deviceType: "iPhone",
            pointSize: SimulatorPointSize(width: 402, height: 874)
        )
    }

    private func makeSimulatorRecord() -> BootedSimulatorRecord {
        BootedSimulatorRecord(
            name: "iPhone",
            udid: "simulator-1",
            runtime: "iOS 27.0",
            deviceType: "iPhone",
            screenSize: nil,
            nativeResolution: nil,
            scale: nil,
            dataPath: nil,
            source: "test"
        )
    }
}
