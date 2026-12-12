import AppKit
import GlidexCore
import Testing
@testable import GlidexCapture

@Suite("Overlay window controller")
@MainActor
struct OverlayWindowControllerTests {
    @Test("a host activation retry cannot show a hidden presentation")
    func activationRetryDoesNotReviveHiddenOverlay() {
        let fixture = makeFixture()
        fixture.controller.show(
            frame: CGRect(x: 10, y: 20, width: 300, height: 600),
            hostWindowNumber: nil,
            hostOwnerPID: 100
        )
        fixture.controller.handleHostApplicationActivated(ownerPID: 100)
        #expect(fixture.scheduler.timings == [.hostActivationRetry])

        fixture.controller.hide()
        fixture.scheduler.runAll()

        #expect(fixture.panel.orders == [.front, .front, .out])
        #expect(!fixture.panel.isVisible)
    }

    @Test("a Space callback from the previous presentation cannot reorder the next one")
    func staleSpaceCallbackDoesNotReorderNextPresentation() {
        let fixture = makeFixture()
        fixture.controller.show(
            frame: CGRect(x: 10, y: 20, width: 300, height: 600),
            hostWindowNumber: nil,
            hostOwnerPID: 100
        )
        fixture.controller.handleActiveSpaceChanged()
        #expect(fixture.scheduler.timings == [.nextRunLoop])
        fixture.controller.hide()
        fixture.controller.show(
            frame: CGRect(x: 40, y: 50, width: 320, height: 640),
            hostWindowNumber: nil,
            hostOwnerPID: 100
        )

        fixture.scheduler.runAll()

        #expect(fixture.panel.orders == [.front, .out, .front])
        #expect(fixture.panel.isVisible)
    }

    @Test("clicking an already active host restores the overlay above it")
    func clickOutsideOverlayReordersAboveHost() {
        let fixture = makeFixture()
        fixture.controller.setFollowsHostOcclusion(true)
        fixture.controller.handleClickOutsideOverlay()
        #expect(fixture.panel.orders.isEmpty)

        fixture.controller.show(
            frame: CGRect(x: 10, y: 20, width: 300, height: 600),
            hostWindowNumber: 42,
            hostOwnerPID: 100
        )
        fixture.controller.handleClickOutsideOverlay()
        fixture.scheduler.runAll()
        #expect(fixture.panel.orders == Array(repeating: .relative(.above, 42), count: 3))

        fixture.controller.handleClickOutsideOverlay()
        fixture.controller.hide()
        fixture.scheduler.runAll()
        #expect(!fixture.panel.isVisible)
    }

    @Test("hidden preference changes do not order the panel and the next show uses them")
    func hiddenPreferenceChangeWaitsForShow() {
        let fixture = makeFixture()
        fixture.controller.hide()

        fixture.controller.setFollowsHostOcclusion(true)
        #expect(fixture.panel.orders == [.out])

        fixture.controller.show(
            frame: CGRect(x: 10, y: 20, width: 300, height: 600),
            hostWindowNumber: 42,
            hostOwnerPID: 100
        )
        #expect(fixture.panel.orders == [.out, .relative(.above, 42)])

        fixture.controller.hide()
        fixture.controller.setFollowsHostOcclusion(false)
        fixture.controller.show(
            frame: CGRect(x: 10, y: 20, width: 300, height: 600),
            hostWindowNumber: 42,
            hostOwnerPID: 100
        )
        #expect(fixture.panel.orders == [.out, .relative(.above, 42), .out, .front])
    }

    private func makeFixture() -> (
        controller: OverlayWindowController,
        panel: FakeOverlayPanel,
        scheduler: ManualOverlayReorderScheduler
    ) {
        let panel = FakeOverlayPanel()
        let scheduler = ManualOverlayReorderScheduler()
        let controller = OverlayWindowController(
            state: GlidexAppState(),
            logger: Logger(),
            window: panel,
            reorderScheduler: scheduler.scheduler,
            observesWorkspace: false
        )
        return (controller, panel, scheduler)
    }
}

@MainActor
private final class ManualOverlayReorderScheduler {
    private var pending: [(OverlayReorderScheduler.Timing, OverlayReorderScheduler.Action)] = []

    var timings: [OverlayReorderScheduler.Timing] { pending.map(\.0) }

    var scheduler: OverlayReorderScheduler {
        OverlayReorderScheduler { [weak self] timing, action in
            self?.pending.append((timing, action))
        }
    }

    func runAll() {
        let scheduled = pending
        pending.removeAll()
        for (_, action) in scheduled {
            action()
        }
    }
}

@MainActor
private final class FakeOverlayPanel: OverlayPanel {
    enum Order: Equatable {
        case front
        case relative(NSWindow.OrderingMode, Int)
        case out
    }

    var frame: CGRect = .zero
    private(set) var isVisible = false
    var alphaValue: CGFloat = 1
    var level: NSWindow.Level = .normal
    var ignoresMouseEvents = false
    let windowNumber = 7
    private(set) var orders: [Order] = []

    func configureForOverlay(contentView: NSView) {
        alphaValue = OverlayPresentation.windowAlpha
    }

    func setFrame(_ frameRect: NSRect, display flag: Bool) {
        frame = frameRect
    }

    func setFrameOrigin(_ point: NSPoint) {
        frame.origin = point
    }

    func orderOut(_ sender: Any?) {
        isVisible = false
        orders.append(.out)
    }

    func orderFrontRegardless() {
        isVisible = true
        orders.append(.front)
    }

    func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        isVisible = true
        orders.append(.relative(place, otherWin))
    }
}
