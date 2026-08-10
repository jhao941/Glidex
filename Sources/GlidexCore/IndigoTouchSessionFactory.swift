import CoreGraphics
import Foundation

package protocol SingleTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(at point: CGPoint)
    func update(to point: CGPoint)
    func end(at point: CGPoint?, delay: TimeInterval)
    func cancel()
}

package protocol TwoFingerTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(finger1: CGPoint, finger2: CGPoint)
    func update(finger1: CGPoint, finger2: CGPoint, delay: TimeInterval)
    func end(finger1: CGPoint?, finger2: CGPoint?, delay: TimeInterval)
    func cancel()
}

package protocol DirectTouchSessionDriver: AnyObject, Sendable {
    var onError: (@Sendable (String) -> Void)? { get set }
    func begin(contacts: [TouchContactPoint])
    func update(contacts: [TouchContactPoint])
    func end(contacts: [TouchContactPoint]?)
    func cancel()
}

extension LiveTouchSession: SingleTouchSessionDriver {}
extension LiveTwoFingerTouchSession: TwoFingerTouchSessionDriver {}
extension LiveDirectTouchSession: DirectTouchSessionDriver {}

package struct IndigoTouchSessionFactory: Sendable {
    package let makeSingle: @Sendable () throws -> any SingleTouchSessionDriver
    package let makeTwoFinger: @Sendable () throws -> any TwoFingerTouchSessionDriver
    package let makeDirect: @Sendable () throws -> any DirectTouchSessionDriver

    package init(
        makeSingle: @escaping @Sendable () throws -> any SingleTouchSessionDriver,
        makeTwoFinger: @escaping @Sendable () throws -> any TwoFingerTouchSessionDriver,
        makeDirect: @escaping @Sendable () throws -> any DirectTouchSessionDriver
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
