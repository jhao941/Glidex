import AppKit
import GlidexCore

@MainActor
protocol OptionAnchorHost: AnyObject {
    var optionAnchorInputAvailable: Bool { get }
    var optionAnchorFixedPoint: SimulatorPoint? { get }

    func optionAnchorCapturePoint(fromDesktop point: DesktopPoint) -> CapturePoint?
    func optionAnchorSimulatorPoint(fromCapture point: CapturePoint) -> SimulatorPoint?
}

@MainActor
final class OptionAnchorController {
    weak var host: (any OptionAnchorHost)?

    private let state: GlidexAppState
    private let inputMonitor: any CaptureInputMonitoring
    private let mouseLocation: () -> DesktopPoint
    private let optionPressed: () -> Bool
    private var isMonitoring = false
    private var monitorGeneration = 0

    init(
        state: GlidexAppState,
        inputMonitor: any CaptureInputMonitoring = AppKitCaptureInputMonitor(),
        mouseLocation: @escaping () -> DesktopPoint = {
            DesktopPoint(NSEvent.mouseLocation)
        },
        optionPressed: @escaping () -> Bool = {
            CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        }
    ) {
        self.state = state
        self.inputMonitor = inputMonitor
        self.mouseLocation = mouseLocation
        self.optionPressed = optionPressed
    }

    func start() {
        guard !isMonitoring else { return }
        isMonitoring = true
        monitorGeneration += 1
        let generation = monitorGeneration
        inputMonitor.start(
            onOptionChange: { [weak self] optionPressed in
                self?.handleObservedOptionChange(
                    optionPressed,
                    generation: generation
                )
            },
            onDirectTouchShortcut: { [weak self] in
                self?.handleObservedDirectTouchShortcut(generation: generation)
            }
        )
    }

    func stop() {
        guard isMonitoring else { return }
        isMonitoring = false
        monitorGeneration += 1
        inputMonitor.stop()
    }

    func refresh() {
        refreshAnchorIndicator()
        refreshOptionPreview()
    }

    func refreshAnchorIndicator() {
        if case let .available(point) = state.snapshot.optionAnchorAvailability {
            state.setOptionAnchorPresentation(
                availability: .available(point),
                indicator: .temporary(point)
            )
            return
        }
        state.setOptionAnchorPresentation(
            availability: state.snapshot.optionAnchorAvailability,
            indicator: restingAnchorIndicator
        )
    }

    func deactivate() {
        state.setOptionAnchorPresentation(
            availability: .inactive,
            indicator: .none
        )
    }

    func handlePointerChanged() {
        guard host?.optionAnchorInputAvailable == true, optionPressed() else { return }
        refreshOptionPreview(optionPressed: true)
    }

    func handlePointerExited() {
        guard host?.optionAnchorInputAvailable == true else { return }
        updateOptionPreview(
            optionPressed: optionPressed(),
            capturePoint: nil
        )
    }

    func currentInputSample() -> GestureInputSample {
        let desktopPoint = mouseLocation()
        let capturePoint = host?.optionAnchorCapturePoint(fromDesktop: desktopPoint)
        let optionPressed = optionPressed()
        updateOptionPreview(
            optionPressed: optionPressed,
            capturePoint: capturePoint
        )
        return GestureInputSample(
            optionPressed: optionPressed,
            globalMouseLocation: desktopPoint,
            captureMouseLocation: capturePoint
        )
    }

    private func handleObservedOptionChange(
        _ optionPressed: Bool,
        generation: Int
    ) {
        guard isMonitoring, generation == monitorGeneration else { return }
        refreshOptionPreview(optionPressed: optionPressed)
    }

    private func handleObservedDirectTouchShortcut(generation: Int) {
        guard isMonitoring, generation == monitorGeneration else { return }
        state.toggleDirectTouchMode()
    }

    private func refreshOptionPreview(optionPressed: Bool? = nil) {
        guard state.snapshot.preferences.inputMode == .navigate,
              host?.optionAnchorInputAvailable == true else {
            state.setOptionAnchorPresentation(
                availability: .inactive,
                indicator: restingAnchorIndicator
            )
            return
        }
        let desktopPoint = mouseLocation()
        updateOptionPreview(
            optionPressed: optionPressed ?? self.optionPressed(),
            capturePoint: host?.optionAnchorCapturePoint(fromDesktop: desktopPoint)
        )
    }

    private func updateOptionPreview(
        optionPressed: Bool,
        capturePoint: CapturePoint?
    ) {
        guard state.snapshot.preferences.inputMode == .navigate, optionPressed else {
            state.setOptionAnchorPresentation(
                availability: .inactive,
                indicator: restingAnchorIndicator
            )
            return
        }
        guard let capturePoint,
              let simulatorPoint = host?.optionAnchorSimulatorPoint(fromCapture: capturePoint) else {
            state.setOptionAnchorPresentation(
                availability: .outsideSimulator,
                indicator: .none
            )
            return
        }
        state.setOptionAnchorPresentation(
            availability: .available(simulatorPoint),
            indicator: .temporary(simulatorPoint)
        )
    }

    private var restingAnchorIndicator: AnchorIndicatorState {
        let mode = state.snapshot.preferences.inputMode
        if (mode == .point || mode == .edge), let point = host?.optionAnchorFixedPoint {
            return .fixed(point)
        }
        return .none
    }
}
