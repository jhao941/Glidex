import CoreGraphics
import Foundation

/// Gesture state is confined to the channel's queue.
public final class LiveTouchSession: @unchecked Sendable {
    private let channel: LiveTouchChannel

    private var isActive = false
    private var currentPoint: CGPoint?

    public var onError: (@Sendable (String) -> Void)? {
        get { channel.onError }
        set { channel.onError = newValue }
    }

    init(hidClient: SimulatorHIDClient, metrics: ScreenMetrics, logger: Logger, dumpsHIDMessages: Bool) {
        self.channel = LiveTouchChannel(
            label: "glidex.live-touch-session",
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    public func begin(at point: CGPoint) {
        channel.enqueue { [self] in
            guard !isActive else {
                channel.logger.warn("live touch begin ignored because a touch is already active")
                return
            }
            let startPoint = channel.clamped(point)
            isActive = true
            currentPoint = startPoint
            sendTouch(at: startPoint, direction: .down, description: "live touch begin")
        }
    }

    public func update(to point: CGPoint) {
        channel.enqueue { [self] in
            guard isActive else {
                channel.logger.warn("live touch update ignored because no touch is active")
                return
            }
            let nextPoint = channel.clamped(point)
            guard currentPoint != nextPoint else { return }
            currentPoint = nextPoint
            sendTouch(at: nextPoint, direction: .down, description: "live touch update")
        }
    }

    public func end(at point: CGPoint? = nil, delay: TimeInterval = 0) {
        channel.enqueue { [self] in
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            guard isActive else { return }
            if let endPoint = point.map(channel.clamped) ?? currentPoint {
                sendTouch(at: endPoint, direction: .up, description: "live touch end")
            }
            currentPoint = nil
            isActive = false
        }
    }

    public func cancel() {
        end()
    }

    public func waitUntilIdle() {
        channel.waitUntilIdle()
    }

    private func sendTouch(at point: CGPoint, direction: TouchDirection, description: String) {
        channel.send(
            description: description,
            detail: "direction=\(direction) point=(\(point.x), \(point.y))"
        ) {
            try TouchMessageBuilder.singleTouch(
                point: point,
                screenPointSize: channel.metrics.pointSize,
                direction: direction,
                target: channel.metrics.touchTarget
            )
        }
    }
}
