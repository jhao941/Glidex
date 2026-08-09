import Dispatch
import Foundation
import SimulatorHIDClientTestSupport
import Testing
@testable import GlidexCore

@Suite("Simulator HID client", .serialized)
struct SimulatorHIDClientTests {
    @Test("asynchronous completion errors reach the caller")
    func asyncCompletionErrorIsReported() async {
        let client = SimulatorHIDClient(rawClient: FailingHIDClient(), logger: Logger())

        await confirmation { completion in
            client.send(message: malloc(1)!, waitForCompletion: false) { error in
                #expect(error == "simulated HID failure")
                completion()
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

private final class FailingHIDClient: NSObject {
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
        completion(NSError(
            domain: "SimulatorHIDClientTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "simulated HID failure"]
        ))
    }
}
