import CoreGraphics
import Foundation
import Testing
@testable import GlidexCapture
@testable import GlidexCore

@Suite("Overlay calibration")
@MainActor
struct OverlayCalibrationTests {
    @Test("an uncalibrated display is shown exactly where the tracker reports it")
    func uncalibratedFramePassesThrough() {
        let calibration = OverlayCalibration(store: makeStore())

        #expect(calibration.adjustedFrame(
            for: makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600)),
            nativeTarget: makeTarget()
        ) == CGRect(x: 10, y: 20, width: 300, height: 600))
    }

    @Test("a committed nudge is reapplied to the same display")
    func committedAdjustmentReplays() {
        let store = makeStore()
        let tracked = makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600))
        let calibration = OverlayCalibration(store: store)
        _ = calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget())
        calibration.trackDisplayFrame(tracked.frame)

        calibration.commit(adjustedFrame: CGRect(x: 14, y: 23, width: 300, height: 600))

        // A fresh instance proves the offset round-tripped through the store rather than
        // surviving only in memory.
        let reloaded = OverlayCalibration(store: store)
        #expect(reloaded.adjustedFrame(
            for: tracked,
            nativeTarget: makeTarget()
        ) == CGRect(x: 14, y: 23, width: 300, height: 600))
    }

    @Test("calibration is scoped to the device it was measured on")
    func adjustmentDoesNotLeakAcrossDevices() {
        let store = makeStore()
        let tracked = makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600))
        let calibration = OverlayCalibration(store: store)
        _ = calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget(udid: "device-a"))
        calibration.trackDisplayFrame(tracked.frame)
        calibration.commit(adjustedFrame: CGRect(x: 14, y: 23, width: 300, height: 600))

        #expect(calibration.adjustedFrame(
            for: tracked,
            nativeTarget: makeTarget(udid: "device-b")
        ) == tracked.frame)
    }

    @Test("committing without a measurement baseline is ignored")
    func commitWithoutTrackedFrameIsIgnored() {
        let store = makeStore()
        let tracked = makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600))
        let calibration = OverlayCalibration(store: store)
        _ = calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget())

        // No trackDisplayFrame call, so there is no baseline to measure the nudge against.
        calibration.commit(adjustedFrame: CGRect(x: 99, y: 99, width: 300, height: 600))

        #expect(calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget()) == tracked.frame)
    }

    @Test("a restored checkpoint undoes a profile loaded for another display")
    func checkpointRestoresPreviousProfile() {
        let store = makeStore()
        let first = makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600))
        let second = makeTracked(frame: CGRect(x: 500, y: 20, width: 300, height: 600))
        let calibration = OverlayCalibration(store: store)
        _ = calibration.adjustedFrame(for: first, nativeTarget: makeTarget())
        calibration.trackDisplayFrame(first.frame)
        calibration.commit(adjustedFrame: CGRect(x: 14, y: 23, width: 300, height: 600))

        let checkpoint = calibration.checkpoint()
        _ = calibration.adjustedFrame(for: second, nativeTarget: makeTarget())
        calibration.restore(checkpoint)

        #expect(calibration.adjustedFrame(
            for: first,
            nativeTarget: makeTarget()
        ) == CGRect(x: 14, y: 23, width: 300, height: 600))
    }

    @Test("both reset and invalidate reload the stored profile, but only reset drops the baseline")
    func resetAndInvalidateDiffer() {
        let store = makeStore()
        let tracked = makeTracked(frame: CGRect(x: 10, y: 20, width: 300, height: 600))
        let adjusted = CGRect(x: 14, y: 23, width: 300, height: 600)
        let calibration = OverlayCalibration(store: store)
        _ = calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget())
        calibration.trackDisplayFrame(tracked.frame)
        calibration.commit(adjustedFrame: adjusted)

        calibration.invalidateProfile()
        #expect(calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget()) == adjusted)

        calibration.reset()
        #expect(calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget()) == adjusted)
        // Reset also clears the baseline, so the next commit cannot measure a nudge.
        calibration.commit(adjustedFrame: CGRect(x: 99, y: 99, width: 300, height: 600))
        #expect(calibration.adjustedFrame(for: tracked, nativeTarget: makeTarget()) == adjusted)
    }

    private func makeStore() -> CalibrationProfileStore {
        CalibrationProfileStore(store: MemoryCalibrationStorage())
    }

    private func makeTracked(frame: CGRect) -> SimulatorWindowTracker.Target {
        SimulatorWindowTracker.Target(
            descriptor: SimulatorDisplayDescriptor(
                hostKind: .deviceHub,
                ownerPID: 42,
                windowFrame: frame.insetBy(dx: -8, dy: -8),
                contentFrame: frame
            ),
            kind: .screen,
            hostBundleURL: nil,
            observedElement: nil
        )
    }

    private func makeTarget(
        udid: String = "test-device",
        pointSize: SimulatorPointSize = SimulatorPointSize(width: 402, height: 874)
    ) -> SimulatorTarget {
        SimulatorTarget(
            name: "iPhone",
            udid: udid,
            runtime: "iOS 27.0",
            deviceType: "iPhone",
            pointSize: pointSize
        )
    }
}

private final class MemoryCalibrationStorage: GlidexPreferencesStoring {
    private var storage: [String: Data] = [:]

    func data(forKey key: String) -> Data? { storage[key] }
    func setData(_ value: Data?, forKey key: String) { storage[key] = value }
}
