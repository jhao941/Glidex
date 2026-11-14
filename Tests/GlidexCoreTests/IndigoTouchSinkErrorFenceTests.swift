import CoreGraphics
import Foundation
import Testing
@testable import GlidexCore

@Suite("Indigo touch sink error fence")
struct IndigoTouchSinkErrorFenceTests {
    @Test(
        "device changes retire cancel and delayed errors for every live session kind",
        arguments: TestSessionKind.allCases
    )
    @MainActor
    func deviceChangeRetiresOldSessionErrors(kind: TestSessionKind) throws {
        let factory = FakeTouchSessionFactory()
        let scheduler = TestErrorDeliveryScheduler()
        let router = TouchSessionErrorRouter(schedule: scheduler.schedule)
        let sink = IndigoTouchSink(
            sessionFactory: factory.sessionFactory,
            logger: Logger(),
            errorRouter: router
        )
        let recorder = SinkErrorRecorder()
        sink.onError = { message in recorder.messages.append(message) }

        sink.receive(.begin(snapshot(kind: kind)))
        let oldSession = try #require(factory.session(kind: kind, at: 0))
        oldSession.emitError("current")
        scheduler.runAll()
        #expect(recorder.messages == ["current"])
        recorder.messages.removeAll()

        oldSession.errorOnCancel = "cancel during retirement"
        oldSession.afterCancelError = { [scheduler] in
            MainActor.assumeIsolated { scheduler.runAll() }
        }
        sink.prepareForDeviceChange()
        oldSession.emitError("late old session")

        sink.receive(.begin(snapshot(kind: kind)))
        let newSession = try #require(factory.session(kind: kind, at: 1))
        newSession.emitError("new session")
        scheduler.runAll()

        #expect(oldSession.cancelCount == 1)
        #expect(factory.sessionCount(kind: kind) == 2)
        #expect(recorder.messages == ["new session"])
    }

    @Test(
        "ending a gesture reuses its current-generation session and keeps errors enabled",
        arguments: TestSessionKind.allCases
    )
    @MainActor
    func sameGenerationReuseKeepsErrorReporting(kind: TestSessionKind) throws {
        let factory = FakeTouchSessionFactory()
        let scheduler = TestErrorDeliveryScheduler()
        let sink = IndigoTouchSink(
            sessionFactory: factory.sessionFactory,
            logger: Logger(),
            errorRouter: TouchSessionErrorRouter(schedule: scheduler.schedule)
        )
        let recorder = SinkErrorRecorder()
        sink.onError = { message in recorder.messages.append(message) }
        let gestureID = UUID()
        let first = snapshot(kind: kind, gestureID: gestureID)
        let update = snapshot(kind: kind, gestureID: gestureID, pointOffset: 5)

        sink.receive(.begin(first))
        sink.receive(.update(update))
        sink.receive(.end(update))
        sink.receive(.begin(snapshot(kind: kind)))
        let reused = try #require(factory.session(kind: kind, at: 0))
        reused.emitError("reused session")
        scheduler.runAll()

        #expect(factory.sessionCount(kind: kind) == 1)
        #expect(reused.beginCount == 2)
        #expect(reused.updateCount == 1)
        #expect(reused.endCount == 1)
        switch kind {
        case .single:
            #expect(reused.delays == [0])
        case .twoFinger:
            #expect(reused.delays == [0, 0])
        case .direct:
            #expect(reused.delays.isEmpty)
        }
        #expect(recorder.messages == ["reused session"])
    }

    @Test(
        "overlapping gestures never share an active session and reuse one only after it becomes idle",
        arguments: TestSessionKind.allCases
    )
    @MainActor
    func overlappingGesturesReuseOnlyIdleSessions(kind: TestSessionKind) throws {
        let factory = FakeTouchSessionFactory()
        let sink = IndigoTouchSink(
            sessionFactory: factory.sessionFactory,
            logger: Logger()
        )
        let firstGestureID = UUID()
        let secondGestureID = UUID()
        let thirdGestureID = UUID()

        sink.receive(.begin(snapshot(kind: kind, gestureID: firstGestureID)))
        let firstSession = try #require(factory.session(kind: kind, at: 0))

        sink.receive(.begin(snapshot(kind: kind, gestureID: secondGestureID)))
        let secondSession = try #require(factory.session(kind: kind, at: 1))

        #expect(factory.sessionCount(kind: kind) == 2)
        #expect(firstSession !== secondSession)
        #expect(firstSession.beginCount == 1)
        #expect(secondSession.beginCount == 1)

        sink.receive(.end(snapshot(
            kind: kind,
            gestureID: firstGestureID,
            pointOffset: 5
        )))
        sink.receive(.begin(snapshot(kind: kind, gestureID: thirdGestureID)))

        #expect(factory.sessionCount(kind: kind) == 2)
        #expect(factory.session(kind: kind, at: 0) === firstSession)
        #expect(firstSession.beginCount == 2)
        #expect(firstSession.endCount == 1)
        #expect(secondSession.beginCount == 1)
        #expect(secondSession.endCount == 0)

        sink.receive(.end(snapshot(kind: kind, gestureID: secondGestureID)))
        sink.receive(.end(snapshot(kind: kind, gestureID: thirdGestureID)))
    }

    @Test(
        "waiting for idle drains both the active session and the one kept for reuse",
        arguments: TestSessionKind.allCases
    )
    @MainActor
    func waitUntilIdleDrainsActiveAndReusableSessions(kind: TestSessionKind) throws {
        let factory = FakeTouchSessionFactory()
        let sink = IndigoTouchSink(
            sessionFactory: factory.sessionFactory,
            logger: Logger()
        )
        let finishedGestureID = UUID()

        sink.receive(.begin(snapshot(kind: kind, gestureID: finishedGestureID)))
        sink.receive(.begin(snapshot(kind: kind)))
        sink.receive(.end(snapshot(kind: kind, gestureID: finishedGestureID)))
        let reusableSession = try #require(factory.session(kind: kind, at: 0))
        let activeSession = try #require(factory.session(kind: kind, at: 1))

        sink.waitUntilIdle()

        #expect(reusableSession.waitCount == 1)
        #expect(activeSession.waitCount == 1)
    }

    @Test("factory failures are delivered only while their attachment generation is current")
    @MainActor
    func factoryFailuresRespectRetirement() {
        let failingFactory = IndigoTouchSessionFactory(
            makeSingle: { throw TestSessionFactoryError.failed },
            makeTwoFinger: { throw TestSessionFactoryError.failed },
            makeDirect: { throw TestSessionFactoryError.failed }
        )

        let currentScheduler = TestErrorDeliveryScheduler()
        let currentSink = IndigoTouchSink(
            sessionFactory: failingFactory,
            logger: Logger(),
            errorRouter: TouchSessionErrorRouter(schedule: currentScheduler.schedule)
        )
        let currentRecorder = SinkErrorRecorder()
        currentSink.onError = { message in currentRecorder.messages.append(message) }
        currentSink.receive(.begin(snapshot(kind: .single)))
        currentScheduler.runAll()
        #expect(currentRecorder.messages.count == 1)

        let retiredScheduler = TestErrorDeliveryScheduler()
        let retiredSink = IndigoTouchSink(
            sessionFactory: failingFactory,
            logger: Logger(),
            errorRouter: TouchSessionErrorRouter(schedule: retiredScheduler.schedule)
        )
        let retiredRecorder = SinkErrorRecorder()
        retiredSink.onError = { message in retiredRecorder.messages.append(message) }
        retiredSink.receive(.begin(snapshot(kind: .single)))
        retiredSink.prepareForDeviceChange()
        retiredScheduler.runAll()
        #expect(retiredRecorder.messages.isEmpty)
    }

    private func snapshot(
        kind: TestSessionKind,
        gestureID: UUID = UUID(),
        pointOffset: CGFloat = 0
    ) -> TouchTransactionSnapshot {
        let contactCount = kind == .twoFinger ? 2 : 1
        return TouchTransactionSnapshot(
            gestureID: gestureID,
            source: .mouse,
            intent: kind == .direct ? .directTouch : .navigate,
            anchor: SimulatorPoint(x: 0, y: 0),
            contacts: (0..<contactCount).map { index in
                TouchContactPoint(
                    identifier: index,
                    point: SimulatorPoint(
                        x: CGFloat(20 + index * 10) + pointOffset,
                        y: 30
                    )
                )
            }
        )
    }
}

enum TestSessionKind: CaseIterable, Sendable {
    case single
    case twoFinger
    case direct
}

private enum TestSessionFactoryError: Error {
    case failed
}

@MainActor
private final class SinkErrorRecorder {
    var messages: [String] = []
}

private final class FakeTouchSessionFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [TestSessionKind: [FakeTouchSession]] = [:]

    var sessionFactory: IndigoTouchSessionFactory {
        IndigoTouchSessionFactory(
            makeSingle: { [self] in makeSession(kind: .single) },
            makeTwoFinger: { [self] in makeSession(kind: .twoFinger) },
            makeDirect: { [self] in makeSession(kind: .direct) }
        )
    }

    func session(kind: TestSessionKind, at index: Int) -> FakeTouchSession? {
        lock.lock()
        defer { lock.unlock() }
        guard sessions[kind, default: []].indices.contains(index) else { return nil }
        return sessions[kind]?[index]
    }

    func sessionCount(kind: TestSessionKind) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions[kind]?.count ?? 0
    }

    private func makeSession(kind: TestSessionKind) -> FakeTouchSession {
        let session = FakeTouchSession()
        lock.lock()
        sessions[kind, default: []].append(session)
        lock.unlock()
        return session
    }
}

private final class FakeTouchSession: SingleTouchSessionDriver,
    TwoFingerTouchSessionDriver,
    DirectTouchSessionDriver,
    @unchecked Sendable {
    private let lock = NSLock()
    private var errorHandler: (@Sendable (String) -> Void)?
    private var storedErrorOnCancel: String?
    private var storedAfterCancelError: (@Sendable () -> Void)?
    private var storedCancelCount = 0
    private var storedBeginCount = 0
    private var storedUpdateCount = 0
    private var storedEndCount = 0
    private var storedWaitCount = 0
    private var storedDelays: [TimeInterval] = []

    var onError: (@Sendable (String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return errorHandler
        }
        set {
            lock.lock()
            errorHandler = newValue
            lock.unlock()
        }
    }

    var errorOnCancel: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedErrorOnCancel
        }
        set {
            lock.lock()
            storedErrorOnCancel = newValue
            lock.unlock()
        }
    }

    var waitCount: Int { locked { storedWaitCount } }

    var cancelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCancelCount
    }

    var afterCancelError: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedAfterCancelError
        }
        set {
            lock.lock()
            storedAfterCancelError = newValue
            lock.unlock()
        }
    }

    var beginCount: Int { locked { storedBeginCount } }
    var updateCount: Int { locked { storedUpdateCount } }
    var endCount: Int { locked { storedEndCount } }
    var delays: [TimeInterval] { locked { storedDelays } }

    func emitError(_ message: String) {
        onError?(message)
    }

    func begin(at point: CGPoint) { recordBegin() }
    func update(to point: CGPoint) { recordUpdate() }
    func end(at point: CGPoint?, delay: TimeInterval) { recordEnd(delay: delay) }

    func begin(finger1: CGPoint, finger2: CGPoint) { recordBegin() }
    func update(finger1: CGPoint, finger2: CGPoint, delay: TimeInterval) {
        recordUpdate(delay: delay)
    }
    func end(finger1: CGPoint?, finger2: CGPoint?, delay: TimeInterval) {
        recordEnd(delay: delay)
    }

    func begin(contacts: [TouchContactPoint]) { recordBegin() }
    func update(contacts: [TouchContactPoint]) { recordUpdate() }
    func end(contacts: [TouchContactPoint]?) { recordEnd() }
    func waitUntilIdle() { locked { storedWaitCount += 1 } }

    func cancel() {
        lock.lock()
        storedCancelCount += 1
        let message = storedErrorOnCancel
        let handler = errorHandler
        let afterError = storedAfterCancelError
        lock.unlock()
        if let message { handler?(message) }
        afterError?()
    }

    private func recordBegin() {
        lock.lock()
        storedBeginCount += 1
        lock.unlock()
    }

    private func recordUpdate(delay: TimeInterval? = nil) {
        lock.lock()
        storedUpdateCount += 1
        if let delay { storedDelays.append(delay) }
        lock.unlock()
    }

    private func recordEnd(delay: TimeInterval? = nil) {
        lock.lock()
        storedEndCount += 1
        if let delay { storedDelays.append(delay) }
        lock.unlock()
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
