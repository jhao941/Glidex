import CoreGraphics
import Foundation

package protocol SingleTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(at point: CGPoint)
    func update(to point: CGPoint)
    func end(at point: CGPoint?, delay: TimeInterval)
    func cancel()
    /// Blocks until every touch already handed to the session has been submitted to HID.
    func waitUntilIdle()
}

package protocol TwoFingerTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(finger1: CGPoint, finger2: CGPoint)
    func update(finger1: CGPoint, finger2: CGPoint, delay: TimeInterval)
    func end(finger1: CGPoint?, finger2: CGPoint?, delay: TimeInterval)
    func cancel()
    /// Blocks until every touch already handed to the session has been submitted to HID.
    func waitUntilIdle()
}

package protocol DirectTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(contacts: [TouchContactPoint])
    func update(contacts: [TouchContactPoint])
    func end(contacts: [TouchContactPoint]?)
    func cancel()
    /// Blocks until every touch already handed to the session has been submitted to HID.
    func waitUntilIdle()
}

extension LiveTouchSession: SingleTouchSessionDriver {}
extension LiveTwoFingerTouchSession: TwoFingerTouchSessionDriver {}
extension LiveDirectTouchSession: DirectTouchSessionDriver {}

package struct IndigoTouchSessionFactory {
    package let makeSingle: () throws -> any SingleTouchSessionDriver
    package let makeTwoFinger: () throws -> any TwoFingerTouchSessionDriver
    package let makeDirect: () throws -> any DirectTouchSessionDriver

    package init(
        makeSingle: @escaping () throws -> any SingleTouchSessionDriver,
        makeTwoFinger: @escaping () throws -> any TwoFingerTouchSessionDriver,
        makeDirect: @escaping () throws -> any DirectTouchSessionDriver
    ) {
        self.makeSingle = makeSingle
        self.makeTwoFinger = makeTwoFinger
        self.makeDirect = makeDirect
    }

    init(injector: SimulatorInjector) {
        self.init(
            makeSingle: { try injector.makeLiveTouchSession() },
            makeTwoFinger: { try injector.makeLiveTwoFingerTouchSession() },
            makeDirect: { try injector.makeLiveDirectTouchSession() }
        )
    }
}
