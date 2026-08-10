import Dispatch
import Foundation
import SimulatorHIDClientTestSupport
import Testing
@testable import GlidexCore

@Suite("Simulator HID client", .serialized)
struct SimulatorHIDClientTests {
    @Test("synchronous completion errors are thrown")
    func syncCompletionErrorIsThrown() {
        let client = SimulatorHIDClient(rawClient: FailingHIDClient(), logger: Logger())

        let error = thrownDescription {
            try client.sendAndWait(consuming: malloc(1)!, timeout: 0.05)
        }

        #expect(error == "HID send failed: simulated HID failure")
    }

    @Test("synchronous send timeout is thrown without waiting one second")
    func syncTimeoutIsThrown() {
        let client = SimulatorHIDClient(rawClient: NeverCompletingHIDClient(), logger: Logger())

        let error = thrownDescription {
            try client.sendAndWait(consuming: malloc(1)!, timeout: 0.01)
        }

        #expect(error == "HID send failed: timed out waiting for HID send completion; delivery outcome is unknown")
    }

    @Test("a synchronous late completion keeps its message lease alive after timeout")
    func syncLateCompletionAfterTimeoutIsSafe() async {
        await confirmation { lateCompletion in
            let rawClient = DelayedCompletionHIDClient { messageWasIntact, freeWhenDone in
                #expect(messageWasIntact)
                #expect(freeWhenDone == false)
                lateCompletion()
            }
            let client = SimulatorHIDClient(rawClient: rawClient, logger: Logger())
            let message = malloc(1)!
            message.storeBytes(of: UInt8(0xA5), as: UInt8.self)

            let error = thrownDescription {
                try client.sendAndWait(consuming: message, timeout: 0.001)
            }

            #expect(error == "HID send failed: timed out waiting for HID send completion; delivery outcome is unknown")
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    @Test("synchronous completion does not depend on the main queue")
    @MainActor
    func syncCompletionUsesNonMainQueue() {
        #expect(Thread.isMainThread)
        let client = SimulatorHIDClient(rawClient: QueuedFailingHIDClient(), logger: Logger())

        let error = thrownDescription {
            try client.sendAndWait(consuming: malloc(1)!, timeout: 0.1)
        }

        #expect(error == "HID send failed: simulated queued HID failure")
    }

    @Test("invalid synchronous timeouts fail before submission", arguments: [Double.nan, -1, Double.greatestFiniteMagnitude])
    func invalidSyncTimeoutIsRejected(timeout: Double) {
        let client = SimulatorHIDClient(rawClient: UnexpectedSendHIDClient(), logger: Logger())

        let error = thrownDescription {
            try client.sendAndWait(consuming: malloc(1)!, timeout: timeout)
        }

        #expect(error == "HID send failed: HID send timeout must be finite, nonnegative, and representable")
    }

    @Test("missing send selector fails synchronously")
    func missingSelectorIsThrown() {
        let client = SimulatorHIDClient(rawClient: NSObject(), logger: Logger())

        let error = thrownDescription {
            try client.sendAndWait(consuming: malloc(1)!, timeout: 0.05)
        }

        #expect(error == "HID send failed: target does not respond to sendWithMessage:freeWhenDone:completionQueue:completion:")
    }

    @Test("asynchronous completion errors reach the caller")
    func asyncCompletionErrorIsReported() async {
        let client = SimulatorHIDClient(rawClient: FailingHIDClient(), logger: Logger())

        await confirmation { completion in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == "simulated HID failure")
                completion()
            }
        }
    }

    @Test("dropping an asynchronous completion releases its Swift context")
    func droppedAsyncCompletionReleasesContext() {
        let client = SimulatorHIDClient(rawClient: NeverCompletingHIDClient(), logger: Logger())
        weak var weakProbe: LifetimeProbe?

        autoreleasepool {
            let probe = LifetimeProbe()
            weakProbe = probe
            client.sendAsynchronously(consuming: malloc(1)!) { [probe] _ in
                _ = probe
                Issue.record("a dropped completion must not invoke its callback")
            }
        }

        #expect(weakProbe == nil)
    }

    @Test("asynchronous completion followed by an exception finishes once")
    func asyncCompletionThenExceptionFinishesOnce() async {
        let rawClient = st_hid_test_send_client(.completionThenThrow)
        let client = SimulatorHIDClient(rawClient: rawClient, logger: Logger())

        await confirmation(expectedCount: 1) { completed in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == "simulated HID failure")
                completed()
            }
        }
    }

    @Test("an asynchronous exception wins over a queued late completion exactly once")
    func asyncExceptionThenQueuedCompletionFinishesOnce() async {
        let rawClient = st_hid_test_send_client(.queuedCompletionThenThrow)
        let client = SimulatorHIDClient(rawClient: rawClient, logger: Logger())

        await confirmation(expectedCount: 1) { completed in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == "simulated HID submission exception")
                completed()
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @Test("duplicate asynchronous completions finish once")
    func duplicateAsyncCompletionsFinishOnce() async {
        let client = SimulatorHIDClient(rawClient: DuplicateCompletionHIDClient(), logger: Logger())

        await confirmation(expectedCount: 1) { completed in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == nil)
                completed()
            }
        }
    }

    @Test("concurrent asynchronous completions finish once")
    func concurrentAsyncCompletionsFinishOnce() async {
        let rawClient = ConcurrentDuplicateCompletionHIDClient()
        let client = SimulatorHIDClient(rawClient: rawClient, logger: Logger())

        await confirmation(expectedCount: 1) { completed in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == nil)
                completed()
            }
            #expect(rawClient.waitForBothCompletions())
        }
    }

    @Test("missing asynchronous selector reports one failure")
    func missingAsyncSelectorFinishesOnce() async {
        let client = SimulatorHIDClient(rawClient: NSObject(), logger: Logger())

        await confirmation(expectedCount: 1) { completed in
            client.sendAsynchronously(consuming: malloc(1)!) { error in
                #expect(error == "target does not respond to sendWithMessage:freeWhenDone:completionQueue:completion:")
                completed()
            }
        }
    }

    @Test("nil initializers fall through using a fresh allocation for every attempt")
    func nilInitializersUseFreshAllocations() throws {
        resetInitializerFixture()
        st_hid_test_configure(.returnNil, .returnNil, .returnSelf)
        defer { st_hid_test_reset() }

        try autoreleasepool {
            let client = try SimulatorHIDClient.makeRawClient(
                hidClientClass: st_hid_test_client_class(),
                simDevice: NSObject(),
                logger: Logger()
            )

            #expect(initializerSelectors() == [
                "initWithDevice:screenID:",
                "initWithDevice:sessionResetQueue:error:sessionResetHandler:",
                "initWithDevice:error:",
            ])
            #expect(initializerReceiverIDs() == [1, 2, 3])
            #expect(st_hid_test_allocation_count() == 3)
            #expect(st_hid_test_deallocation_count() == 2)
            #expect(st_hid_test_allocation_id(client) == 3)
        }
        #expect(st_hid_test_deallocation_count() == 3)
    }

    @Test("a screen initializer exception falls back to a fresh session allocation")
    func screenExceptionFallsBackToFreshSessionAllocation() throws {
        resetInitializerFixture()
        st_hid_test_configure(.throwException, .returnSelf, .throwException)
        let logger = Logger()
        defer { st_hid_test_reset() }

        try autoreleasepool {
            let client = try SimulatorHIDClient.makeRawClient(
                hidClientClass: st_hid_test_client_class(),
                simDevice: NSObject(),
                logger: logger
            )

            #expect(initializerSelectors() == [
                "initWithDevice:screenID:",
                "initWithDevice:sessionResetQueue:error:sessionResetHandler:",
            ])
            #expect(initializerReceiverIDs() == [1, 2])
            #expect(st_hid_test_allocation_count() == 2)
            #expect(st_hid_test_deallocation_count() == 1)
            #expect(st_hid_test_allocation_id(client) == 2)
            #expect(logger.recentEntries().contains { $0.contains("screen initializer exception; falling back") })
        }
        #expect(st_hid_test_deallocation_count() == 2)
    }

    @Test("a session initializer exception falls back to a fresh legacy allocation")
    func sessionExceptionFallsBackToFreshLegacyAllocation() throws {
        resetInitializerFixture()
        st_hid_test_configure(.returnNil, .throwException, .returnSelf)
        let logger = Logger()
        defer { st_hid_test_reset() }

        try autoreleasepool {
            let client = try SimulatorHIDClient.makeRawClient(
                hidClientClass: st_hid_test_client_class(),
                simDevice: NSObject(),
                logger: logger
            )

            #expect(initializerSelectors() == [
                "initWithDevice:screenID:",
                "initWithDevice:sessionResetQueue:error:sessionResetHandler:",
                "initWithDevice:error:",
            ])
            #expect(initializerReceiverIDs() == [1, 2, 3])
            #expect(st_hid_test_allocation_count() == 3)
            #expect(st_hid_test_deallocation_count() == 2)
            #expect(st_hid_test_allocation_id(client) == 3)
            #expect(logger.recentEntries().contains { $0.contains("session initializer exception; falling back") })
        }
        #expect(st_hid_test_deallocation_count() == 3)
    }

    @Test("a replacement returned by the screen initializer stops fallback")
    func screenReplacementStopsFallback() throws {
        resetInitializerFixture()
        st_hid_test_configure(.returnReplacement, .throwException, .throwException)
        defer { st_hid_test_reset() }

        try autoreleasepool {
            let client = try SimulatorHIDClient.makeRawClient(
                hidClientClass: st_hid_test_client_class(),
                simDevice: NSObject(),
                logger: Logger()
            )

            #expect(initializerSelectors() == ["initWithDevice:screenID:"])
            #expect(initializerReceiverIDs() == [1])
            #expect(st_hid_test_allocation_count() == 1)
            #expect(st_hid_test_deallocation_count() == 1)
            #expect(st_hid_test_replacement_allocation_count() == 1)
            #expect(st_hid_test_replacement_deallocation_count() == 0)
            #expect(st_hid_test_is_replacement(client))
        }
        #expect(st_hid_test_replacement_deallocation_count() == 1)
    }

    @Test("a final initializer exception becomes a Glidex error and releases every receiver")
    func finalExceptionBecomesGlidexError() {
        resetInitializerFixture()
        st_hid_test_configure(.returnNil, .returnNil, .throwException)
        defer { st_hid_test_reset() }

        #expect(throws: GlidexError.self) {
            _ = try SimulatorHIDClient.makeRawClient(
                hidClientClass: st_hid_test_client_class(),
                simDevice: NSObject(),
                logger: Logger()
            )
        }
        #expect(initializerSelectors() == [
            "initWithDevice:screenID:",
            "initWithDevice:sessionResetQueue:error:sessionResetHandler:",
            "initWithDevice:error:",
        ])
        #expect(initializerReceiverIDs() == [1, 2, 3])
        #expect(st_hid_test_allocation_count() == 3)
        #expect(st_hid_test_deallocation_count() == 3)
    }
}

private func resetInitializerFixture() {
    st_hid_test_reset()
}

private func initializerSelectors() -> [String] {
    (0..<st_hid_test_call_count()).compactMap { index in
        st_hid_test_selector_at(index).map(String.init(cString:))
    }
}

private func initializerReceiverIDs() -> [UInt] {
    (0..<st_hid_test_call_count()).map(st_hid_test_receiver_id_at)
}

private func thrownDescription(_ body: () throws -> Void) -> String? {
    do {
        try body()
        return nil
    } catch {
        return String(describing: error)
    }
}

private final class FailingHIDClient: NSObject {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        if freeWhenDone {
            free(message)
        }
        completion(NSError(
            domain: "SimulatorHIDClientTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "simulated HID failure"]
        ))
    }
}

private final class NeverCompletingHIDClient: NSObject {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        if freeWhenDone {
            free(message)
        }
        _ = completionQueue
        _ = completion
    }
}

private final class DelayedCompletionHIDClient: NSObject, @unchecked Sendable {
    private let onLateCompletion: @Sendable (Bool, Bool) -> Void

    init(onLateCompletion: @escaping @Sendable (Bool, Bool) -> Void) {
        self.onLateCompletion = onLateCompletion
    }

    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        let messageAddress = UInt(bitPattern: message)
        let onLateCompletion = self.onLateCompletion
        completionQueue.asyncAfter(deadline: .now() + .milliseconds(20)) {
            guard let message = UnsafeMutableRawPointer(bitPattern: messageAddress) else {
                onLateCompletion(false, freeWhenDone)
                return
            }
            let messageWasIntact = message.load(as: UInt8.self) == 0xA5
            if freeWhenDone {
                free(message)
            }
            completion(nil)
            onLateCompletion(messageWasIntact, freeWhenDone)
        }
    }
}

private final class LifetimeProbe: @unchecked Sendable {}

private final class QueuedFailingHIDClient: NSObject {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        if freeWhenDone {
            free(message)
        }
        completionQueue.async {
            completion(NSError(
                domain: "SimulatorHIDClientTests",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "simulated queued HID failure"]
            ))
        }
    }
}

private final class DuplicateCompletionHIDClient: NSObject {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping (NSError?) -> Void
    ) {
        if freeWhenDone {
            free(message)
        }
        _ = completionQueue
        completion(nil)
        completion(NSError(
            domain: "SimulatorHIDClientTests",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "unexpected duplicate completion"]
        ))
    }
}

private final class ConcurrentDuplicateCompletionHIDClient: NSObject, @unchecked Sendable {
    private let firstQueue = DispatchQueue(
        label: "SimulatorHIDClientTests.concurrent-completion.first",
        attributes: .concurrent
    )
    private let secondQueue = DispatchQueue(
        label: "SimulatorHIDClientTests.concurrent-completion.second",
        attributes: .concurrent
    )
    private let ready = DispatchGroup()
    private let gate = DispatchSemaphore(value: 0)
    private let finished = DispatchGroup()

    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        if freeWhenDone {
            free(message)
        }
        _ = completionQueue

        submitCompletion(on: firstQueue, completion: completion)
        submitCompletion(on: secondQueue, completion: completion)
        ready.wait()
        gate.signal()
        gate.signal()
    }

    func waitForBothCompletions() -> Bool {
        finished.wait(timeout: .now() + .seconds(1)) == .success
    }

    private func submitCompletion(
        on queue: DispatchQueue,
        completion: @escaping @Sendable (NSError?) -> Void
    ) {
        ready.enter()
        finished.enter()
        queue.async { [gate, ready, finished] in
            ready.leave()
            gate.wait()
            completion(nil)
            finished.leave()
        }
    }
}

private final class UnexpectedSendHIDClient: NSObject {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:)
    func send(
        message: UnsafeMutableRawPointer,
        freeWhenDone: Bool,
        completionQueue: DispatchQueue,
        completion: @escaping (NSError?) -> Void
    ) {
        Issue.record("send should not be called for an invalid timeout")
        if freeWhenDone {
            free(message)
        }
        _ = completionQueue
        completion(nil)
    }
}
