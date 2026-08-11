import Foundation

/// Synchronizes a live session's error callback across its work and HID completion queues.
final class TouchSessionFailureHandler: @unchecked Sendable {
    typealias Handler = @Sendable (String) -> Void

    private let lock = NSLock()
    private var handler: Handler?

    var onError: Handler? {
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

    func report(_ message: String) {
        lock.lock()
        let callback = handler
        lock.unlock()
        callback?(message)
    }
}
