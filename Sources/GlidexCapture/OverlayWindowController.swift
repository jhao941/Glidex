import AppKit
import GlidexCore

@MainActor
final class OverlayWindowController {
    private enum CalibrationDrag {
        case move(startFrame: CGRect, startPoint: CapturePoint)
        case resize(startFrame: CGRect, startPoint: CapturePoint)
    }

    private let state: GlidexAppState
    private let window: any OverlayPanel
    private let captureView: CaptureView
    private let reorderScheduler: OverlayReorderScheduler
    private var stateObserver: UUID?
    private var calibrationDrag: CalibrationDrag?
    private var acceptedInput = false
    private var orderingState = OverlayWindowOrderingState()
    private var followsHostOcclusion = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var hostClickMonitor: Any?

    var onInputDeactivated: (() -> Void)?
    var onMouseDown: ((CapturePoint) -> Void)?
    var onMouseDragged: ((CapturePoint) -> Void)?
    var onMouseUp: ((CapturePoint) -> Void)?
    var onMouseMoved: ((CapturePoint) -> Void)?
    var onMouseExited: (() -> Void)?
    var onCalibrationFrameChange: ((CGRect) -> Void)?

    init(
        state: GlidexAppState,
        logger: Logger,
        window: (any OverlayPanel)? = nil,
        reorderScheduler: OverlayReorderScheduler = .live,
        observesWorkspace: Bool = true
    ) {
        self.state = state
        self.window = window ?? NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.captureView = CaptureView(frame: .zero, logger: logger)
        self.reorderScheduler = reorderScheduler

        configureWindow()
        configureInput()
        if observesWorkspace {
            observeWorkspace()
        }
        stateObserver = state.observe { [weak self] snapshot in
            self?.apply(snapshot)
        }
    }

    func show(frame: CGRect, hostWindowNumber: Int?, hostOwnerPID: pid_t) {
        guard frame.width > 0, frame.height > 0 else { return }
        let presentation = orderingState.present(
            hostWindowNumber: hostWindowNumber,
            hostOwnerPID: hostOwnerPID
        )
        window.setFrame(frame, display: true)
        orderRelativeToHost(presentation)
    }

    func hide() {
        orderingState.hide()
        window.orderOut(nil)
    }

    func capturePoint(fromDesktop point: DesktopPoint) -> CapturePoint? {
        guard window.frame.contains(point.cgPoint) else { return nil }
        return CapturePoint(
            x: point.x - window.frame.minX,
            y: point.y - window.frame.minY
        )
    }

    var frame: CGRect { window.frame }
    var isVisible: Bool { window.isVisible }

    var windowAlpha: CGFloat { window.alphaValue }

    var ignoresMouseEvents: Bool { window.ignoresMouseEvents }
    var windowNumber: Int { window.windowNumber }

    func setFollowsHostOcclusion(_ follows: Bool) {
        guard followsHostOcclusion != follows else { return }
        followsHostOcclusion = follows
        orderRelativeToHost()
    }

    private func configureWindow() {
        window.configureForOverlay(contentView: captureView)
    }

    private func configureInput() {
        captureView.onMouseDown = { [weak self] point in
            guard let self else { return }
            if state.snapshot.isCalibrationMode {
                beginCalibration(at: point)
            } else {
                onMouseDown?(point)
            }
        }
        captureView.onMouseDragged = { [weak self] point in
            guard let self else { return }
            if state.snapshot.isCalibrationMode {
                updateCalibration(to: point)
            } else {
                onMouseDragged?(point)
            }
        }
        captureView.onMouseUp = { [weak self] point in
            guard let self else { return }
            if state.snapshot.isCalibrationMode {
                calibrationDrag = nil
                onCalibrationFrameChange?(window.frame)
            } else {
                onMouseUp?(point)
            }
        }
        captureView.onMouseMoved = { [weak self] point in
            self?.onMouseMoved?(point)
        }
        captureView.onMouseExited = { [weak self] in
            self?.onMouseExited?()
        }
    }

    private func apply(_ snapshot: GlidexAppSnapshot) {
        let presentation = OverlayPresentation(snapshot: snapshot)
        if OverlayPresentation.requiresCancellation(
            previouslyAcceptedInput: acceptedInput,
            presentation: presentation
        ) {
            onInputDeactivated?()
        }
        acceptedInput = presentation.acceptsInput
        window.ignoresMouseEvents = !presentation.acceptsInput
        window.alphaValue = OverlayPresentation.windowAlpha
        captureView.render(snapshot: snapshot)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
            let ownerPID: pid_t
            if SimulatorDisplayHostKind(bundleIdentifier: application.bundleIdentifier) != nil {
                let pids = DisplayHostProcessResolver.processIDs(for: application)
                guard pids.count == 1, let pid = pids.first else { return }
                ownerPID = pid
            } else {
                ownerPID = application.processIdentifier
            }
            Task { @MainActor [weak self] in
                self?.handleHostApplicationActivated(ownerPID: ownerPID)
            }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleActiveSpaceChanged()
            }
        })
        // Clicking a host that is already active raises its window over the overlay without
        // any activation notification. Clicks on the overlay itself are not reported here.
        hostClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleClickOutsideOverlay()
            }
        }
    }

    func handleHostApplicationActivated(ownerPID: pid_t) {
        guard let presentation = orderingState.currentPresentation(
            forHostOwnerPID: ownerPID
        ) else { return }
        orderRelativeToHost(presentation)
        reorderScheduler.schedule(.hostActivationRetry) { [weak self, presentation] in
            self?.orderRelativeToHost(presentation)
        }
    }

    /// Restores the overlay to just above its host. A window covering the host stays in front
    /// of both, so this is safe for clicks in any application.
    func handleClickOutsideOverlay() {
        guard followsHostOcclusion, let presentation = orderingState.current else { return }
        orderRelativeToHost(presentation)
        // The host raises its window while handling the click, which can be after this.
        reorderScheduler.schedule(.hostActivationRetry) { [weak self, presentation] in
            self?.orderRelativeToHost(presentation)
        }
    }

    func handleActiveSpaceChanged() {
        guard let presentation = orderingState.current else { return }
        reorderScheduler.schedule(.nextRunLoop) { [weak self, presentation] in
            self?.orderRelativeToHost(presentation)
        }
    }

    private func orderRelativeToHost(
        _ expectedPresentation: OverlayWindowOrderingState.Presentation? = nil
    ) {
        guard let presentation = expectedPresentation ?? orderingState.current,
              let ordering = orderingState.ordering(
                for: presentation,
                followsHostOcclusion: followsHostOcclusion
              ) else { return }
        switch ordering {
        case .floating:
            window.level = .floating
            window.orderFrontRegardless()
        case let .above(hostWindowNumber):
            window.level = .normal
            window.order(.above, relativeTo: hostWindowNumber)
        }
    }

    private func beginCalibration(at point: CapturePoint) {
        let resizeSize: CGFloat = 28
        let resizeRect = CGRect(
            x: window.frame.width - resizeSize,
            y: 0,
            width: resizeSize,
            height: resizeSize
        )
        if resizeRect.contains(point.cgPoint) {
            calibrationDrag = .resize(startFrame: window.frame, startPoint: point)
        } else {
            calibrationDrag = .move(startFrame: window.frame, startPoint: point)
        }
    }

    private func updateCalibration(to point: CapturePoint) {
        guard let calibrationDrag else { return }
        switch calibrationDrag {
        case let .move(startFrame, startPoint):
            window.setFrameOrigin(CGPoint(
                x: startFrame.minX + point.x - startPoint.x,
                y: startFrame.minY + point.y - startPoint.y
            ))
        case let .resize(startFrame, startPoint):
            let width = max(180, startFrame.width + point.x - startPoint.x)
            let height = max(320, startFrame.height - point.y + startPoint.y)
            let frame = CGRect(
                x: startFrame.minX,
                y: startFrame.maxY - height,
                width: width,
                height: height
            )
            window.setFrame(frame, display: true)
        }
    }
}
