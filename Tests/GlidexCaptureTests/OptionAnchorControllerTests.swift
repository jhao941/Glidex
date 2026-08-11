import AppKit
import GlidexCore
import Testing
@testable import GlidexCapture

@Suite("Option anchor controller")
@MainActor
struct OptionAnchorControllerTests {
    @Test("monitor lifecycle is idempotent and rejects callbacks from old generations")
    func monitorLifecycle() {
        let harness = makeHarness()

        harness.controller.start()
        harness.controller.start()
        #expect(harness.monitor.startCount == 1)

        let firstCallbacks = harness.monitor.currentCallbacks
        firstCallbacks.optionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.controller.stop()
        harness.controller.stop()
        #expect(harness.monitor.stopCount == 1)

        harness.state.setOptionAnchorAvailability(.inactive)
        harness.state.setAnchorIndicator(.none)
        firstCallbacks.optionChange(true)
        firstCallbacks.directTouchShortcut()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)
        #expect(harness.state.snapshot.preferences.inputMode == .navigate)

        harness.controller.start()
        #expect(harness.monitor.startCount == 2)
        let secondCallbacks = harness.monitor.currentCallbacks

        firstCallbacks.optionChange(true)
        firstCallbacks.directTouchShortcut()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.preferences.inputMode == .navigate)

        secondCallbacks.optionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))
        secondCallbacks.directTouchShortcut()
        #expect(harness.state.snapshot.preferences.inputMode == .directTouch)
    }

    @Test("observed modifier edges use the event state instead of the polled state")
    func observedModifierState() {
        let harness = makeHarness(optionPressed: false)
        harness.controller.start()

        harness.monitor.sendOptionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))
        #expect(harness.state.snapshot.anchorIndicator == .temporary(harness.host.simulatorPoint!))

        harness.input.optionPressed = true
        harness.monitor.sendOptionChange(false)
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)
    }

    @Test("preview changes publish one coherent anchor presentation")
    func coherentPresentationPublication() {
        let harness = makeHarness()
        var snapshots: [GlidexAppSnapshot] = []
        let observer = harness.state.observe { snapshots.append($0) }
        snapshots.removeAll()
        harness.controller.start()

        harness.monitor.sendOptionChange(true)

        #expect(snapshots.count == 1)
        #expect(snapshots.first?.optionAnchorAvailability == .available(harness.host.simulatorPoint!))
        #expect(snapshots.first?.anchorIndicator == .temporary(harness.host.simulatorPoint!))
        harness.state.removeObserver(observer)
    }

    @Test("Navigate preview distinguishes inside, outside, and release")
    func navigatePreview() {
        let harness = makeHarness()
        harness.controller.start()

        harness.monitor.sendOptionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))
        #expect(harness.state.snapshot.anchorIndicator == .temporary(harness.host.simulatorPoint!))

        harness.host.capturePoint = nil
        harness.monitor.sendOptionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .outsideSimulator)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.host.capturePoint = CapturePoint(x: 30, y: 40)
        harness.host.simulatorPoint = nil
        harness.monitor.sendOptionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .outsideSimulator)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.host.simulatorPoint = SimulatorPoint(x: 80, y: 120)
        harness.monitor.sendOptionChange(true)
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(SimulatorPoint(x: 80, y: 120)))
        #expect(harness.state.snapshot.anchorIndicator == .temporary(SimulatorPoint(x: 80, y: 120)))

        harness.monitor.sendOptionChange(false)
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)
    }

    @Test("Point and Edge use the fixed anchor while Direct Touch clears it")
    func fixedAndUnavailableModes() {
        let harness = makeHarness(optionPressed: true)
        let fixedPoint = SimulatorPoint(x: 55, y: 610)
        harness.host.fixedPoint = fixedPoint

        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.state.setInputMode(.point)
        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .fixed(fixedPoint))

        harness.state.setAnchorLocked(true)
        harness.controller.refresh()
        #expect(harness.state.snapshot.anchorLockState == .locked)
        #expect(harness.state.snapshot.anchorIndicator == .fixed(fixedPoint))

        harness.state.setInputMode(.edge)
        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .fixed(fixedPoint))

        harness.state.setInputMode(.directTouch)
        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)
    }

    @Test("calibration and disabled boundaries clear a temporary Navigate preview")
    func unavailableBoundaries() {
        let harness = makeHarness(optionPressed: true)

        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.state.setCalibrationMode(true)
        harness.host.inputAvailable = false
        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.state.setCalibrationMode(false)
        harness.host.inputAvailable = true
        harness.controller.refresh()
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.state.setEnabled(false)
        harness.host.inputAvailable = false
        harness.controller.refresh()
        #expect(harness.state.snapshot.status == .paused)
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.state.setEnabled(true)
        harness.state.setInputMode(.point)
        harness.host.fixedPoint = SimulatorPoint(x: 12, y: 34)
        harness.controller.refresh()
        #expect(harness.state.snapshot.anchorIndicator == .fixed(SimulatorPoint(x: 12, y: 34)))
        harness.controller.deactivate()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)
    }

    @Test("pointer changes refresh only while Option input is available")
    func pointerChanges() {
        let harness = makeHarness(optionPressed: false)

        harness.controller.handlePointerChanged()
        #expect(harness.host.captureRequests.isEmpty)

        harness.input.optionPressed = true
        harness.controller.handlePointerChanged()
        #expect(harness.host.captureRequests == [harness.input.mouseLocation])
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.host.inputAvailable = false
        harness.input.mouseLocation = DesktopPoint(x: 700, y: 500)
        harness.controller.handlePointerChanged()
        #expect(harness.host.captureRequests.count == 1)
    }

    @Test("pointer exit distinguishes a held Option preview from an ordinary exit")
    func pointerExit() {
        let harness = makeHarness(optionPressed: true)

        harness.controller.handlePointerChanged()
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.controller.handlePointerExited()
        #expect(harness.state.snapshot.optionAnchorAvailability == .outsideSimulator)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.input.optionPressed = false
        harness.controller.handlePointerExited()
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.state.snapshot.anchorIndicator == .none)

        harness.host.inputAvailable = false
        harness.state.setOptionAnchorAvailability(.outsideSimulator)
        harness.controller.handlePointerExited()
        #expect(harness.state.snapshot.optionAnchorAvailability == .outsideSimulator)
    }

    @Test("raw input samples read current pointer and modifier values")
    func currentInputSample() {
        let harness = makeHarness(optionPressed: true)

        let first = harness.controller.currentInputSample()
        #expect(first == GestureInputSample(
            optionPressed: true,
            globalMouseLocation: DesktopPoint(x: 400, y: 300),
            captureMouseLocation: CapturePoint(x: 30, y: 40)
        ))
        #expect(harness.state.snapshot.optionAnchorAvailability == .available(harness.host.simulatorPoint!))

        harness.input.optionPressed = false
        harness.input.mouseLocation = DesktopPoint(x: 900, y: 650)
        harness.host.capturePoint = CapturePoint(x: 90, y: 65)
        let second = harness.controller.currentInputSample()
        #expect(second == GestureInputSample(
            optionPressed: false,
            globalMouseLocation: DesktopPoint(x: 900, y: 650),
            captureMouseLocation: CapturePoint(x: 90, y: 65)
        ))
        #expect(harness.state.snapshot.optionAnchorAvailability == .inactive)
        #expect(harness.host.captureRequests == [
            DesktopPoint(x: 400, y: 300),
            DesktopPoint(x: 900, y: 650),
        ])
    }

    @Test("Direct Touch shortcut toggles only while monitoring")
    func directTouchShortcutLifecycle() {
        let harness = makeHarness()
        harness.controller.start()

        harness.monitor.sendDirectTouchShortcut()
        #expect(harness.state.snapshot.preferences.inputMode == .directTouch)
        harness.monitor.sendDirectTouchShortcut()
        #expect(harness.state.snapshot.preferences.inputMode == .navigate)

        harness.controller.stop()
        harness.monitor.sendDirectTouchShortcut()
        #expect(harness.state.snapshot.preferences.inputMode == .navigate)
    }

    @Test("Direct Touch shortcut requires an exact non-repeating chord")
    func directTouchShortcutMatching() {
        #expect(CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "d",
            modifierFlags: [.control, .option]
        ))
        #expect(CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "D",
            modifierFlags: [.control, .option]
        ))
        #expect(!CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "d",
            modifierFlags: [.control, .option],
            isRepeat: true
        ))
        #expect(!CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "d",
            modifierFlags: [.control]
        ))
        #expect(!CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "d",
            modifierFlags: [.control, .option, .shift]
        ))
        #expect(!CaptureInputShortcut.isDirectTouchToggle(
            charactersIgnoringModifiers: "x",
            modifierFlags: [.control, .option]
        ))
    }

    private func makeHarness(
        optionPressed: Bool = false
    ) -> OptionAnchorHarness {
        let state = GlidexAppState(snapshot: GlidexAppSnapshot(status: .active))
        let host = TestOptionAnchorHost()
        let monitor = TestCaptureInputMonitor()
        let input = TestOptionInput(optionPressed: optionPressed)
        let controller = OptionAnchorController(
            state: state,
            inputMonitor: monitor,
            mouseLocation: { input.mouseLocation },
            optionPressed: { input.optionPressed }
        )
        controller.host = host
        return OptionAnchorHarness(
            state: state,
            host: host,
            monitor: monitor,
            input: input,
            controller: controller
        )
    }
}

@MainActor
private struct OptionAnchorHarness {
    let state: GlidexAppState
    let host: TestOptionAnchorHost
    let monitor: TestCaptureInputMonitor
    let input: TestOptionInput
    let controller: OptionAnchorController
}

@MainActor
private final class TestOptionAnchorHost: OptionAnchorHost {
    var inputAvailable = true
    var fixedPoint: SimulatorPoint?
    var capturePoint: CapturePoint? = CapturePoint(x: 30, y: 40)
    var simulatorPoint: SimulatorPoint? = SimulatorPoint(x: 120, y: 240)
    private(set) var captureRequests: [DesktopPoint] = []

    var optionAnchorInputAvailable: Bool { inputAvailable }
    var optionAnchorFixedPoint: SimulatorPoint? { fixedPoint }

    func optionAnchorCapturePoint(fromDesktop point: DesktopPoint) -> CapturePoint? {
        captureRequests.append(point)
        return capturePoint
    }

    func optionAnchorSimulatorPoint(fromCapture point: CapturePoint) -> SimulatorPoint? {
        simulatorPoint
    }
}

@MainActor
private final class TestCaptureInputMonitor: CaptureInputMonitoring {
    struct Callbacks {
        let optionChange: @MainActor (Bool) -> Void
        let directTouchShortcut: @MainActor () -> Void
    }

    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var callbacks: [Callbacks] = []

    var currentCallbacks: Callbacks {
        callbacks[callbacks.count - 1]
    }

    func start(
        onOptionChange: @escaping @MainActor (Bool) -> Void,
        onDirectTouchShortcut: @escaping @MainActor () -> Void
    ) {
        startCount += 1
        callbacks.append(Callbacks(
            optionChange: onOptionChange,
            directTouchShortcut: onDirectTouchShortcut
        ))
    }

    func stop() {
        stopCount += 1
    }

    func sendOptionChange(_ optionPressed: Bool) {
        currentCallbacks.optionChange(optionPressed)
    }

    func sendDirectTouchShortcut() {
        currentCallbacks.directTouchShortcut()
    }
}

@MainActor
private final class TestOptionInput {
    var mouseLocation = DesktopPoint(x: 400, y: 300)
    var optionPressed: Bool

    init(optionPressed: Bool) {
        self.optionPressed = optionPressed
    }
}
