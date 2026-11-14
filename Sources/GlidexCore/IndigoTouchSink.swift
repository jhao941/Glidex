import Foundation

/// Receives transactions serially from its owning coordinator or replay engine.
public final class IndigoTouchSink: DeviceAwareTouchSink {
    private enum ActiveSession {
        case single(any SingleTouchSessionDriver)
        case twoFinger(any TwoFingerTouchSessionDriver)
        case directTouch(any DirectTouchSessionDriver)
    }

    private let sessionFactory: IndigoTouchSessionFactory
    private let logger: Logger
    private let errorRouter: TouchSessionErrorRouter
    private var sessions: [UUID: ActiveSession] = [:]
    private var reusableSingleSession: (any SingleTouchSessionDriver)?
    private var reusableTwoFingerSession: (any TwoFingerTouchSessionDriver)?
    private var reusableDirectTouchSession: (any DirectTouchSessionDriver)?
    public var onError: (@MainActor @Sendable (String) -> Void)? {
        get { errorRouter.onError }
        set { errorRouter.onError = newValue }
    }

    public init(injector: SimulatorInjector, logger: Logger) {
        self.sessionFactory = IndigoTouchSessionFactory(injector: injector)
        self.logger = logger
        self.errorRouter = TouchSessionErrorRouter()
    }

    package init(
        sessionFactory: IndigoTouchSessionFactory,
        logger: Logger,
        errorRouter: TouchSessionErrorRouter = TouchSessionErrorRouter()
    ) {
        self.sessionFactory = sessionFactory
        self.logger = logger
        self.errorRouter = errorRouter
    }

    public func receive(_ event: TouchLifecycleEvent) {
        logger.touch(event)
        switch event {
        case let .begin(snapshot):
            begin(snapshot)
        case let .update(snapshot):
            update(snapshot)
        case let .end(snapshot):
            finish(snapshot, cancelled: false)
        case let .cancel(snapshot):
            finish(snapshot, cancelled: true)
        }
    }

    public func prepareForDeviceChange() {
        errorRouter.retire()
        for session in sessions.values {
            switch session {
            case let .single(session):
                session.cancel()
            case let .twoFinger(session):
                session.cancel()
            case let .directTouch(session):
                session.cancel()
            }
        }
        sessions.removeAll()
        reusableSingleSession = nil
        reusableTwoFingerSession = nil
        reusableDirectTouchSession = nil
        logger.info("touch sink prepared for device change")
    }

    /// Blocks until every touch this sink has accepted has been submitted to HID. A caller
    /// that is about to exit needs this: sessions submit on their own queues, so a final
    /// touch-up can otherwise be lost and leave a contact held down in the Simulator.
    public func waitUntilIdle() {
        for session in sessions.values {
            switch session {
            case let .single(session):
                session.waitUntilIdle()
            case let .twoFinger(session):
                session.waitUntilIdle()
            case let .directTouch(session):
                session.waitUntilIdle()
            }
        }
        reusableSingleSession?.waitUntilIdle()
        reusableTwoFingerSession?.waitUntilIdle()
        reusableDirectTouchSession?.waitUntilIdle()
    }

    private func begin(_ snapshot: TouchTransactionSnapshot) {
        guard sessions[snapshot.gestureID] == nil else {
            logger.warn("touch sink ignored duplicate begin gestureID=\(snapshot.gestureID)")
            return
        }

        do {
            if snapshot.intent == .directTouch {
                guard DirectTouchContactLimits.supports(snapshot.contacts.count) else {
                    logger.warn("touch sink unsupported Direct Touch contact count=\(snapshot.contacts.count) gestureID=\(snapshot.gestureID)")
                    return
                }
                let session = try directTouchSession()
                sessions[snapshot.gestureID] = .directTouch(session)
                session.begin(contacts: snapshot.contacts)
                return
            }
            switch snapshot.contacts.count {
            case 1:
                let session = try singleTouchSession()
                sessions[snapshot.gestureID] = .single(session)
                session.begin(at: snapshot.contacts[0].point.cgPoint)
            case 2:
                let session = try twoFingerTouchSession()
                sessions[snapshot.gestureID] = .twoFinger(session)
                session.begin(
                    finger1: snapshot.contacts[0].point.cgPoint,
                    finger2: snapshot.contacts[1].point.cgPoint
                )
            default:
                logger.warn("touch sink unsupported contact count=\(snapshot.contacts.count) gestureID=\(snapshot.gestureID)")
            }
        } catch {
            logger.error("touch sink begin failed gestureID=\(snapshot.gestureID): \(error)")
            errorRouter.reportCurrent(String(describing: error))
        }
    }

    private func singleTouchSession() throws -> any SingleTouchSessionDriver {
        if let reusableSingleSession {
            self.reusableSingleSession = nil
            return reusableSingleSession
        }
        let session = try sessionFactory.makeSingle()
        session.onError = errorRouter.makeSessionReporter()
        return session
    }

    private func twoFingerTouchSession() throws -> any TwoFingerTouchSessionDriver {
        if let reusableTwoFingerSession {
            self.reusableTwoFingerSession = nil
            return reusableTwoFingerSession
        }
        let session = try sessionFactory.makeTwoFinger()
        session.onError = errorRouter.makeSessionReporter()
        return session
    }

    private func directTouchSession() throws -> any DirectTouchSessionDriver {
        if let reusableDirectTouchSession {
            self.reusableDirectTouchSession = nil
            return reusableDirectTouchSession
        }
        let session = try sessionFactory.makeDirect()
        session.onError = errorRouter.makeSessionReporter()
        return session
    }

    private func update(_ snapshot: TouchTransactionSnapshot) {
        guard let session = sessions[snapshot.gestureID] else { return }
        switch session {
        case let .single(session):
            guard let contact = snapshot.contacts.first else { return }
            session.update(to: contact.point.cgPoint)
        case let .twoFinger(session):
            guard snapshot.contacts.count >= 2 else { return }
            session.update(
                finger1: snapshot.contacts[0].point.cgPoint,
                finger2: snapshot.contacts[1].point.cgPoint,
                delay: 0
            )
        case let .directTouch(session):
            session.update(contacts: snapshot.contacts)
        }
    }

    private func finish(_ snapshot: TouchTransactionSnapshot, cancelled: Bool) {
        guard let session = sessions.removeValue(forKey: snapshot.gestureID) else { return }
        switch session {
        case let .single(session):
            if cancelled {
                session.cancel()
            } else {
                session.end(at: snapshot.contacts.first?.point.cgPoint, delay: 0)
            }
            if reusableSingleSession == nil {
                reusableSingleSession = session
            }
        case let .twoFinger(session):
            if cancelled {
                session.cancel()
            } else {
                session.end(
                    finger1: snapshot.contacts.first?.point.cgPoint,
                    finger2: snapshot.contacts.dropFirst().first?.point.cgPoint,
                    delay: 0
                )
            }
            if reusableTwoFingerSession == nil {
                reusableTwoFingerSession = session
            }
        case let .directTouch(session):
            if cancelled {
                session.cancel()
            } else {
                session.end(contacts: snapshot.contacts)
            }
            if reusableDirectTouchSession == nil {
                reusableDirectTouchSession = session
            }
        }
    }
}
