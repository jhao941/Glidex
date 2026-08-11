import Foundation
import Testing
@testable import GlidexCore

@Suite("Touch session failure handler")
struct TouchSessionFailureHandlerTests {
    @Test("replacing and clearing the callback takes effect for subsequent reports")
    func replaceAndClear() {
        let handler = TouchSessionFailureHandler()
        let messages = LockedMessages()

        handler.onError = { messages.append("first:\($0)") }
        handler.report("one")
        handler.onError = { messages.append("second:\($0)") }
        handler.report("two")
        handler.onError = nil
        handler.report("ignored")

        #expect(messages.values == ["first:one", "second:two"])
    }

    @Test("a callback can replace itself because reports invoke it outside the lock")
    func callbackCanReplaceItself() {
        let handler = TouchSessionFailureHandler()
        let messages = LockedMessages()

        handler.onError = { message in
            messages.append("initial:\(message)")
            handler.onError = { messages.append("replacement:\($0)") }
        }

        handler.report("one")
        handler.report("two")

        #expect(messages.values == ["initial:one", "replacement:two"])
    }

    @Test("concurrent callback replacement and reporting does not lose reports")
    func concurrentSetAndReport() async {
        let handler = TouchSessionFailureHandler()
        let deliveryCount = LockedCounter()
        let first: TouchSessionFailureHandler.Handler = { _ in deliveryCount.increment() }
        let second: TouchSessionFailureHandler.Handler = { _ in deliveryCount.increment() }
        let reporterCount = 4
        let setterCount = 4
        let iterations = 2_000
        handler.onError = first

        await withTaskGroup(of: Void.self) { group in
            for reporter in 0..<reporterCount {
                group.addTask {
                    for index in 0..<iterations {
                        handler.report("\(reporter):\(index)")
                    }
                }
            }
            for setter in 0..<setterCount {
                group.addTask {
                    for index in 0..<iterations {
                        handler.onError = (setter + index).isMultiple(of: 2) ? first : second
                    }
                }
            }
        }

        #expect(deliveryCount.value == reporterCount * iterations)
    }
}

private final class LockedMessages: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ message: String) {
        lock.lock()
        storage.append(message)
        lock.unlock()
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}
