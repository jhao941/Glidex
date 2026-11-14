import CoreGraphics
import Dispatch
import Foundation

/// What every live touch session shares: the serial queue its gesture state is confined
/// to, the HID client it submits through, and failure reporting. A session adds only its
/// own contact bookkeeping on top.
final class LiveTouchChannel: @unchecked Sendable {
    let metrics: ScreenMetrics
    let logger: Logger

    private let hidClient: SimulatorHIDClient
    private let dumpsHIDMessages: Bool
    private let logsTouchEvents: Bool
    private let queue: DispatchQueue
    private let failureHandler = TouchSessionFailureHandler()

    init(
        label: String,
        hidClient: SimulatorHIDClient,
        metrics: ScreenMetrics,
        logger: Logger,
        dumpsHIDMessages: Bool
    ) {
        self.queue = DispatchQueue(label: label)
        self.hidClient = hidClient
        self.metrics = metrics
        self.logger = logger
        self.dumpsHIDMessages = dumpsHIDMessages
        self.logsTouchEvents = ProcessInfo.processInfo.environment["GLIDEX_LOG_TOUCH_EVENTS"] == "1"
    }

    var onError: (@Sendable (String) -> Void)? {
        get { failureHandler.onError }
        set { failureHandler.onError = newValue }
    }

    func enqueue(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }

    /// Blocks until every touch already enqueued has been submitted to HID.
    func waitUntilIdle() {
        queue.sync {}
    }

    func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 0), metrics.pointSize.width),
            y: min(max(point.y, 0), metrics.pointSize.height)
        )
    }

    /// Builds one message and submits it. `detail` is evaluated only when touch-event
    /// logging is enabled.
    func send(
        description: String,
        detail: @autoclosure () -> String,
        build: () throws -> UnsafeMutableRawPointer
    ) {
        do {
            let message = try build()
            if logsTouchEvents {
                logger.info("\(description) \(detail())")
            }
            if dumpsHIDMessages {
                logger.info("message \(TouchMessageBuilder.describe(message))")
            }
            hidClient.sendAsynchronously(consuming: message) { [weak self] error in
                guard let error else { return }
                self?.reportFailure(description: description, message: error)
            }
        } catch {
            reportFailure(description: description, message: String(describing: error))
        }
    }

    private func reportFailure(description: String, message: String) {
        logger.error("\(description) failed: \(message)")
        failureHandler.report(message)
    }
}
