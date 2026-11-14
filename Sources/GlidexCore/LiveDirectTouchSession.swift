import CoreGraphics
import Foundation

/// Gesture state is confined to the channel's queue.
public final class LiveDirectTouchSession: @unchecked Sendable {
    private let channel: LiveTouchChannel

    private var currentContacts: [TouchContactPoint] = []

    public var onError: (@Sendable (String) -> Void)? {
        get { channel.onError }
        set { channel.onError = newValue }
    }

    init(hidClient: SimulatorHIDClient, metrics: ScreenMetrics, logger: Logger, dumpsHIDMessages: Bool) {
        self.channel = LiveTouchChannel(
            label: "glidex.live-direct-touch-session",
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    public func begin(contacts: [TouchContactPoint]) {
        channel.enqueue { [self] in
            guard currentContacts.isEmpty else {
                channel.logger.warn("live Direct Touch begin ignored because a touch is already active")
                return
            }
            guard supports(contacts) else { return }
            currentContacts = clamped(contacts)
            send(
                contacts: DirectTouchFramePlanner.begin(currentContacts),
                description: "live Direct Touch begin"
            )
        }
    }

    public func update(contacts: [TouchContactPoint]) {
        channel.enqueue { [self] in
            guard !currentContacts.isEmpty else {
                channel.logger.warn("live Direct Touch update ignored because no touch is active")
                return
            }
            guard supports(contacts) else { return }
            let nextContacts = clamped(contacts)
            guard nextContacts != currentContacts else { return }
            let messageFrames = DirectTouchFramePlanner.update(from: currentContacts, to: nextContacts)
            currentContacts = nextContacts
            for messageContacts in messageFrames {
                send(contacts: messageContacts, description: "live Direct Touch update")
            }
        }
    }

    public func end(contacts: [TouchContactPoint]? = nil) {
        channel.enqueue { [self] in
            guard !currentContacts.isEmpty else { return }
            let finalContacts = contacts.flatMap { supports($0) ? clamped($0) : nil } ?? currentContacts
            send(
                contacts: DirectTouchFramePlanner.end(
                    currentContacts: currentContacts,
                    finalContacts: finalContacts
                ),
                description: "live Direct Touch end"
            )
            currentContacts = []
        }
    }

    public func cancel() {
        end()
    }

    public func waitUntilIdle() {
        channel.waitUntilIdle()
    }

    private func supports(_ contacts: [TouchContactPoint]) -> Bool {
        guard DirectTouchContactLimits.supports(contacts.count) else {
            channel.logger.warn("live Direct Touch unsupported contact count=\(contacts.count)")
            return false
        }
        return true
    }

    private func clamped(_ contacts: [TouchContactPoint]) -> [TouchContactPoint] {
        contacts.sorted { $0.identifier < $1.identifier }.map { contact in
            TouchContactPoint(
                identifier: contact.identifier,
                point: SimulatorPoint(channel.clamped(contact.point.cgPoint))
            )
        }
    }

    private func send(contacts: [DirectTouchContact], description: String) {
        channel.send(
            description: description,
            detail: "contacts=" + contacts
                .map { "\($0.identifier):\($0.phase)@(\($0.point.x), \($0.point.y))" }
                .joined(separator: " ")
        ) {
            try TouchMessageBuilder.directTouch(
                contacts: contacts,
                screenPointSize: channel.metrics.pointSize,
                target: channel.metrics.touchTarget
            )
        }
    }
}
