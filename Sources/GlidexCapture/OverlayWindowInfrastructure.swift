import AppKit
import GlidexCore

@MainActor
protocol OverlayPanel: AnyObject {
    var frame: CGRect { get }
    var isVisible: Bool { get }
    var alphaValue: CGFloat { get set }
    var level: NSWindow.Level { get set }
    var ignoresMouseEvents: Bool { get set }
    var windowNumber: Int { get }

    func configureForOverlay(contentView: NSView)
    func setFrame(_ frameRect: NSRect, display flag: Bool)
    func setFrameOrigin(_ point: NSPoint)
    func orderOut(_ sender: Any?)
    func orderFrontRegardless()
    func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int)
}

extension NSPanel: OverlayPanel {
    func configureForOverlay(contentView: NSView) {
        isOpaque = false
        backgroundColor = .clear
        alphaValue = OverlayPresentation.windowAlpha
        hasShadow = false
        level = .normal
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.contentView = contentView
    }
}

struct OverlayReorderScheduler {
    enum Timing: Equatable, Sendable {
        case nextRunLoop
        case hostActivationRetry
    }

    typealias Action = @MainActor @Sendable () -> Void
    let schedule: @MainActor @Sendable (Timing, @escaping Action) -> Void

    static let live = OverlayReorderScheduler { timing, action in
        switch timing {
        case .nextRunLoop:
            DispatchQueue.main.async {
                MainActor.assumeIsolated { action() }
            }
        case .hostActivationRetry:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                MainActor.assumeIsolated { action() }
            }
        }
    }
}
