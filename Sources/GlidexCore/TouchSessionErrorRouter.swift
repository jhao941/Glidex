import Foundation

/// Keeps errors from retired HID sessions from crossing an attachment boundary.
package final class TouchSessionErrorRouter: @unchecked Sendable {
    package typealias Handler = @MainActor @Sendable (String) -> Void
    package typealias Delivery = @MainActor @Sendable () -> Void

    private struct Token: Sendable {
        let generation: UInt64
    }

    private let lock = NSLock()
    private let schedule: @Sendable (@escaping Delivery) -> Void
    private var generation: UInt64 = 0
    private var handler: Handler?

    package init(
        schedule: @escaping @Sendable (@escaping Delivery) -> Void = { delivery in
            Task { @MainActor in delivery() }
        }
    ) {
        self.schedule = schedule
    }

    package var onError: Handler? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return handler
        }
        set {
            lock.lock()
            handler = newValue
            lock.unlock()
        }
    }

    package func makeSessionReporter() -> @Sendable (String) -> Void {
        let token = currentToken()
        return { [weak self] message in
            self?.enqueue(message, token: token)
        }
    }

    package func reportCurrent(_ message: String) {
        enqueue(message, token: currentToken())
    }

    package func retire() {
        lock.lock()
        generation &+= 1
        lock.unlock()
    }

    private func currentToken() -> Token {
        lock.lock()
        defer { lock.unlock() }
        return Token(generation: generation)
    }

    private func enqueue(_ message: String, token: Token) {
        schedule { [weak self] in
            guard let handler = self?.handler(ifCurrent: token) else { return }
            handler(message)
        }
    }

    private func handler(ifCurrent token: Token) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        guard token.generation == generation else { return nil }
        return handler
    }
}
