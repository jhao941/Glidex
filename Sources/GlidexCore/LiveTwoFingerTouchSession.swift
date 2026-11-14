import CoreGraphics
import Foundation

/// Gesture state is confined to the channel's queue.
public final class LiveTwoFingerTouchSession: @unchecked Sendable {
    private let channel: LiveTouchChannel

    private var isActive = false
    private var currentFingers: (CGPoint, CGPoint)?

    public var onError: (@Sendable (String) -> Void)? {
        get { channel.onError }
        set { channel.onError = newValue }
    }

    init(hidClient: SimulatorHIDClient, metrics: ScreenMetrics, logger: Logger, dumpsHIDMessages: Bool) {
        self.channel = LiveTouchChannel(
            label: "glidex.live-two-finger-touch-session",
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    public func begin(finger1: CGPoint, finger2: CGPoint) {
        channel.enqueue { [self] in
            guard !isActive else {
                channel.logger.warn("live two-finger begin ignored because a touch is already active")
                return
            }
            let fingers = (channel.clamped(finger1), channel.clamped(finger2))
            isActive = true
            currentFingers = fingers
            sendTouch(fingers: fingers, direction: .down, description: "live two-finger begin")
        }
    }

    public func update(finger1: CGPoint, finger2: CGPoint, delay: TimeInterval = 0) {
        channel.enqueue { [self] in
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            guard isActive else {
                channel.logger.warn("live two-finger update ignored because no touch is active")
                return
            }
            let fingers = (channel.clamped(finger1), channel.clamped(finger2))
            currentFingers = fingers
            sendTouch(fingers: fingers, direction: .down, description: "live two-finger update")
        }
    }

    public func end(finger1: CGPoint? = nil, finger2: CGPoint? = nil, delay: TimeInterval = 0) {
        channel.enqueue { [self] in
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            guard isActive else { return }
            if let fingers = endingFingers(finger1: finger1, finger2: finger2) {
                sendTouch(fingers: fingers, direction: .up, description: "live two-finger end")
            }
            currentFingers = nil
            isActive = false
        }
    }

    public func cancel() {
        end()
    }

    public func waitUntilIdle() {
        channel.waitUntilIdle()
    }

    private func endingFingers(finger1: CGPoint?, finger2: CGPoint?) -> (CGPoint, CGPoint)? {
        if let finger1, let finger2 {
            return (channel.clamped(finger1), channel.clamped(finger2))
        }
        return currentFingers
    }

    private func sendTouch(fingers: (CGPoint, CGPoint), direction: TouchDirection, description: String) {
        channel.send(
            description: description,
            detail: "direction=\(direction) finger1=(\(fingers.0.x), \(fingers.0.y)) finger2=(\(fingers.1.x), \(fingers.1.y))"
        ) {
            try TouchMessageBuilder.twoFingerTouch(
                finger1: fingers.0,
                finger2: fingers.1,
                screenPointSize: channel.metrics.pointSize,
                direction: direction,
                target: channel.metrics.touchTarget
            )
        }
    }
}
