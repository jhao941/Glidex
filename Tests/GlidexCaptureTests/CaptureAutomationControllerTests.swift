import Foundation
import Testing
@testable import GlidexCapture
@testable import GlidexCore

@Suite("Capture automation controller")
@MainActor
struct CaptureAutomationControllerTests {
    @Test("recording saves once and publishes the visible lifecycle")
    func recordingLifecycle() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.startRecording()
        let stored = try harness.controller.stopRecording()

        #expect(harness.recorder.state == .idle)
        #expect(stored.recording.name.hasPrefix("Recording "))
        #expect(stored.recording.events.isEmpty)
        #expect(FileManager.default.fileExists(atPath: stored.url.path))
        #expect(states == [.recording, .idle(hasRecording: true)])
    }

    @Test("cancelling a recording discards it and publishes one idle state")
    func cancelRecording() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.startRecording()
        harness.controller.cancelActiveAutomation()
        harness.controller.cancelActiveAutomation()

        #expect(harness.recorder.state == .idle)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(states == [.recording, .idle(hasRecording: false)])
        #expect(harness.replayDriver.stopCount == 0)
        #expect(harness.host.replayStartCount == 0)
        #expect(harness.host.replayEndCount == 0)
        #expect(throws: CaptureAutomationError.self) {
            try harness.controller.stopRecording()
        }
    }

    @Test("replay validation fails before live input boundaries")
    func replayValidationPrecedesSideEffects() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        let stored = harness.portableRecording()
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        #expect(throws: GestureReplayError.self) {
            try harness.controller.replayRecording(
                stored,
                playbackRate: .nan,
                loops: false
            )
        }

        #expect(harness.host.replayStartCount == 0)
        #expect(harness.host.replayEndCount == 0)
        #expect(harness.replayDriver.playAttempts == 0)
        #expect(states.isEmpty)
        #expect(harness.controller.state == .idle(hasRecording: false))
    }

    @Test("replay aborts if its live input boundary invalidates the context")
    func replayBoundaryRevalidatesContext() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }
        harness.host.onReplayWillStart = { [weak host = harness.host] in
            host?.captureAutomationContext = CaptureAutomationContext(
                isOperational: false,
                target: nil
            )
        }

        #expect(throws: CaptureAutomationError.simulatorUnavailable) {
            try harness.controller.replayRecording(
                harness.portableRecording(),
                playbackRate: 1,
                loops: false
            )
        }

        #expect(harness.host.replayStartCount == 1)
        #expect(harness.host.replayEndCount == 1)
        #expect(harness.replayDriver.playAttempts == 0)
        #expect(harness.replayDriver.stopCount == 0)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(states.isEmpty)
    }

    @Test("a target change during the live input boundary reports itself distinctly")
    func replayBoundaryReportsTargetChange() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        harness.host.onReplayWillStart = { [weak host = harness.host] in
            // Still operational, still attached — only the orientation moved, which the
            // prepared plan is already scaled against.
            host?.captureAutomationContext = CaptureAutomationContext(
                isOperational: true,
                target: makeTarget(size: SimulatorPointSize(width: 200, height: 100))
            )
        }

        #expect(throws: CaptureAutomationError.targetChanged) {
            try harness.controller.replayRecording(
                harness.portableRecording(),
                playbackRate: 1,
                loops: false
            )
        }

        #expect(harness.replayDriver.playAttempts == 0)
        #expect(harness.controller.state == .idle(hasRecording: false))
    }

    @Test("every replay outcome closes its boundary and state exactly once")
    func terminalReplayOutcomes() throws {
        let outcomes: [GestureReplayOutcome] = [
            .completed,
            .stopped,
            .failed("simulated failure"),
        ]

        for outcome in outcomes {
            let harness = try makeHarness()
            var states: [CaptureAutomationState] = []
            harness.controller.onStateChange = { states.append($0) }

            try harness.controller.replayRecording(
                harness.portableRecording(),
                playbackRate: 1,
                loops: false
            )
            harness.replayDriver.finish(outcome)

            #expect(harness.host.replayStartCount == 1)
            #expect(harness.host.replayEndCount == 1)
            #expect(harness.replayDriver.playAttempts == 1)
            #expect(states == [
                .replaying("Replay"),
                .idle(hasRecording: false),
            ])
            harness.cleanup()
        }
    }

    @Test("synchronous replay stop does not publish a duplicate idle state")
    func synchronousStopDeduplicatesIdleState() throws {
        let harness = try makeHarness(hasStoredRecording: true)
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.replayRecording(
            harness.portableRecording(),
            playbackRate: 1,
            loops: false
        )
        harness.controller.cancelActiveAutomation()
        harness.controller.cancelActiveAutomation()

        #expect(harness.host.replayStartCount == 1)
        #expect(harness.host.replayEndCount == 1)
        #expect(harness.replayDriver.stopCount == 1)
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: true),
        ])
    }

    @Test("a replay start failure rolls back the boundary synchronously")
    func replayStartFailure() throws {
        // The recording being replayed is portable, so its availability says nothing
        // about the store. Rolling back to the store's own answer keeps "Replay Last
        // Recording" disabled over an empty store, and publishes no state at all
        // because the rollback lands on the state the replay started from.
        for hasStoredRecording in [false, true] {
            let harness = try makeHarness(hasStoredRecording: hasStoredRecording)
            harness.replayDriver.failsToStart = true
            var states: [CaptureAutomationState] = []
            harness.controller.onStateChange = { states.append($0) }

            #expect(throws: AutomationDriverError.self) {
                try harness.controller.replayRecording(
                    harness.portableRecording(),
                    playbackRate: 1,
                    loops: false
                )
            }

            #expect(harness.host.replayStartCount == 1)
            #expect(harness.host.replayEndCount == 1)
            #expect(harness.replayDriver.playAttempts == 1)
            #expect(harness.controller.state == .idle(hasRecording: hasStoredRecording))
            #expect(states.isEmpty)
            harness.cleanup()
        }
    }

    @Test("a replay loop rechecks the latest host context")
    func replayLoopRechecksContext() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.replayRecording(
            harness.portableRecording(),
            playbackRate: 1,
            loops: true
        )
        harness.host.captureAutomationContext = CaptureAutomationContext(
            isOperational: true,
            target: makeTarget(size: SimulatorPointSize(width: 0, height: 0))
        )
        harness.replayDriver.finish(.completed)

        #expect(harness.replayDriver.playAttempts == 1)
        #expect(harness.host.replayEndCount == 1)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: false),
        ])
    }

    @Test("a replay loop stops when the host moves to another device")
    func replayLoopStopsOnDeviceChange() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.replayRecording(
            harness.portableRecording(),
            playbackRate: 1,
            loops: true
        )
        // Operational host, identical geometry: the next cycle would prepare and play
        // cleanly, so only the target identity can keep the loop off the new device.
        harness.host.captureAutomationContext = CaptureAutomationContext(
            isOperational: true,
            target: makeTarget(udid: "other-target")
        )
        harness.replayDriver.finish(.completed)

        #expect(harness.replayDriver.playAttempts == 1)
        #expect(harness.host.replayEndCount == 1)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: false),
        ])
    }

    @Test("a replay loop starts another cycle while the latest context remains valid")
    func replayLoopContinues() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { states.append($0) }

        try harness.controller.replayRecording(
            harness.portableRecording(),
            playbackRate: 1,
            loops: true
        )
        harness.replayDriver.finish(.completed)

        #expect(harness.replayDriver.playAttempts == 2)
        #expect(harness.controller.state == .replaying("Replay"))
        #expect(harness.host.replayEndCount == 0)
        #expect(states == [.replaying("Replay")])

        harness.controller.cancelActiveAutomation()
        harness.controller.cancelActiveAutomation()
        #expect(harness.host.replayEndCount == 1)
        #expect(harness.replayDriver.stopCount == 1)
        #expect(harness.replayDriver.playAttempts == 2)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: false),
        ])
    }

    @Test("a replaying state callback can synchronously cancel the started driver")
    func replayingCallbackCanCancel() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        var states: [CaptureAutomationState] = []
        harness.controller.onStateChange = { [weak controller = harness.controller] state in
            states.append(state)
            if case .replaying = state {
                controller?.cancelActiveAutomation()
            }
        }

        try harness.controller.replayRecording(
            harness.portableRecording(),
            playbackRate: 1,
            loops: false
        )

        #expect(harness.replayDriver.state == .idle)
        #expect(harness.controller.state == .idle(hasRecording: false))
        #expect(harness.host.replayStartCount == 1)
        #expect(harness.host.replayEndCount == 1)
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: false),
        ])
    }

    @Test("an idle callback can start the next replay during synchronous teardown")
    func idleCallbackCanStartNextReplay() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        let stored = harness.portableRecording()
        var states: [CaptureAutomationState] = []
        var restarted = false
        harness.controller.onStateChange = { [weak controller = harness.controller] state in
            states.append(state)
            guard state == .idle(hasRecording: false), !restarted else { return }
            restarted = true
            do {
                try controller?.replayRecording(stored, playbackRate: 1, loops: false)
            } catch {
                Issue.record(error)
            }
        }

        try harness.controller.replayRecording(stored, playbackRate: 1, loops: false)
        harness.controller.cancelActiveAutomation()

        #expect(restarted)
        #expect(harness.replayDriver.playAttempts == 2)
        #expect(harness.replayDriver.state == .replaying)
        #expect(harness.controller.state == .replaying("Replay"))
        #expect(harness.host.replayStartCount == 2)
        #expect(harness.host.replayEndCount == 1)
        #expect(states == [
            .replaying("Replay"),
            .idle(hasRecording: false),
            .replaying("Replay"),
        ])
    }

    private func makeHarness(
        hasStoredRecording: Bool = false
    ) throws -> AutomationHarness {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlidexAutomationTests-\(UUID().uuidString)", isDirectory: true)
        let store = GestureRecordingStore(directoryURL: directoryURL)
        if hasStoredRecording {
            _ = try store.save(sampleRecording(name: "Existing"))
        }
        let recorder = GestureRecorder(timeProvider: { 100 })
        let replayDriver = AutomationReplayDriver()
        let controller = CaptureAutomationController(
            logger: Logger(),
            recorder: recorder,
            replayDriver: replayDriver,
            recordingStore: store,
            dateProvider: { Date(timeIntervalSince1970: 0) }
        )
        let host = AutomationHost(
            context: CaptureAutomationContext(
                isOperational: true,
                target: makeTarget()
            )
        )
        controller.host = host
        return AutomationHarness(
            directoryURL: directoryURL,
            controller: controller,
            recorder: recorder,
            replayDriver: replayDriver,
            host: host
        )
    }

    private func sampleRecording(name: String = "Replay") -> GestureRecording {
        GestureRecording(
            name: name,
            recordedAt: Date(timeIntervalSince1970: 0),
            sourceScreen: RecordingScreen(width: 100, height: 200),
            events: []
        )
    }

    private func makeTarget(
        udid: String = "test-target",
        size: SimulatorPointSize = SimulatorPointSize(width: 100, height: 200)
    ) -> SimulatorTarget {
        SimulatorTarget(
            name: "iPhone",
            udid: udid,
            runtime: "iOS 27.0",
            deviceType: "iPhone",
            pointSize: size
        )
    }
}

@MainActor
private struct AutomationHarness {
    let directoryURL: URL
    let controller: CaptureAutomationController
    let recorder: GestureRecorder
    let replayDriver: AutomationReplayDriver
    let host: AutomationHost

    func portableRecording() -> StoredGestureRecording {
        StoredGestureRecording(
            url: directoryURL.appendingPathComponent("portable.json"),
            recording: GestureRecording(
                name: "Replay",
                recordedAt: Date(timeIntervalSince1970: 0),
                sourceScreen: RecordingScreen(width: 100, height: 200),
                events: []
            )
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directoryURL)
    }
}

@MainActor
private final class AutomationHost: CaptureAutomationHost {
    var captureAutomationContext: CaptureAutomationContext
    var onReplayWillStart: (() -> Void)?
    private(set) var replayStartCount = 0
    private(set) var replayEndCount = 0

    init(context: CaptureAutomationContext) {
        self.captureAutomationContext = context
    }

    func captureAutomationWillStartReplay() {
        replayStartCount += 1
        onReplayWillStart?()
    }

    func captureAutomationDidEndReplay() {
        replayEndCount += 1
    }
}

private enum AutomationDriverError: Error {
    case startFailed
}

@MainActor
private final class AutomationReplayDriver: CaptureReplayDriving {
    private(set) var state: GestureReplayEngine.State = .idle
    private(set) var playAttempts = 0
    private(set) var stopCount = 0
    var failsToStart = false
    private var completion: GestureReplayEngine.Completion?

    func play(
        _ prepared: PreparedGestureReplay,
        completion: GestureReplayEngine.Completion?
    ) throws {
        playAttempts += 1
        if failsToStart {
            throw AutomationDriverError.startFailed
        }
        guard state == .idle else {
            throw GestureReplayError.alreadyReplaying
        }
        state = .replaying
        self.completion = completion
    }

    func stop() {
        stopCount += 1
        finish(.stopped)
    }

    func finish(_ outcome: GestureReplayOutcome) {
        guard state == .replaying else { return }
        state = .idle
        let completion = self.completion
        self.completion = nil
        completion?(outcome)
    }
}
