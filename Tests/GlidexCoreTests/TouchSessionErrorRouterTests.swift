import Testing
@testable import GlidexCore

@Suite("Touch session error router")
struct TouchSessionErrorRouterTests {
    @Test("a callback already queued for main actor delivery is rejected after retirement")
    @MainActor
    func queuedOldErrorIsRejected() {
        let scheduler = TestErrorDeliveryScheduler()
        let router = TouchSessionErrorRouter(schedule: scheduler.schedule)
        let recorder = ErrorRecorder()
        router.onError = { message in recorder.messages.append(message) }
        let oldSession = router.makeSessionReporter()

        oldSession("old session failed")
        router.retire()
        scheduler.runAll()

        #expect(recorder.messages.isEmpty)
    }

    @Test("a factory error queued before retirement is also rejected")
    @MainActor
    func queuedFactoryErrorIsRejected() {
        let scheduler = TestErrorDeliveryScheduler()
        let router = TouchSessionErrorRouter(schedule: scheduler.schedule)
        let recorder = ErrorRecorder()
        router.onError = { message in recorder.messages.append(message) }

        router.reportCurrent("factory failed")
        router.retire()
        scheduler.runAll()

        #expect(recorder.messages.isEmpty)
    }

    @Test("retirement rejects old sessions while a new session still reports errors")
    @MainActor
    func newGenerationStillReports() {
        let scheduler = TestErrorDeliveryScheduler()
        let router = TouchSessionErrorRouter(schedule: scheduler.schedule)
        let recorder = ErrorRecorder()
        router.onError = { message in recorder.messages.append(message) }
        let oldSession = router.makeSessionReporter()

        router.retire()
        let newSession = router.makeSessionReporter()
        oldSession("stale")
        newSession("current")
        scheduler.runAll()

        #expect(recorder.messages == ["current"])
    }

    @Test("the first delivered failure can retire other queued failures")
    @MainActor
    func firstFailureRetiresRemainingFailures() {
        let scheduler = TestErrorDeliveryScheduler()
        let router = TouchSessionErrorRouter(schedule: scheduler.schedule)
        let recorder = ErrorRecorder()
        router.onError = { message in
            recorder.messages.append(message)
            router.retire()
        }
        let session = router.makeSessionReporter()

        session("first")
        session("second")
        scheduler.runAll()

        #expect(recorder.messages.count == 1)
    }
}

@MainActor
private final class ErrorRecorder {
    var messages: [String] = []
}
