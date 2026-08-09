package struct RawTouchAdmissionMachine: Sendable {
    package enum Boundary: Equatable, Sendable {
        case inputModeChanged
        case anchorLockChanged
        case calibrationStarted
        case calibrationEnded
        case replayStarted
        case replayEnded
        case geometryChanged
        case displayHostChanged
        case deviceChanged
        case overlayInputDeactivated
        case streamStopped
    }

    package enum SuppressionReason: Equatable, Sendable {
        case inputUnavailable
        case pointerDenied
        case boundary(Boundary)
    }

    package enum Phase: Equatable, Sendable {
        case ready
        case forwarding
        case suppressing(SuppressionReason)
    }

    package enum Action: Equatable, Sendable {
        case forward
        case ignore
        case cancelAndIgnore
    }

    package private(set) var phase: Phase = .ready
    package init() {}

    package mutating func consume(
        _ frame: RawTouchFrame,
        inputAvailable: Bool,
        startThreshold: Int,
        authorizeStart: () -> Bool
    ) -> Action {
        let activeContactCount = frame.contacts.lazy.filter(\.isActive).count

        guard inputAvailable else {
            let shouldCancel = phase == .forwarding
            if activeContactCount == 0 {
                phase = .ready
            } else if case .suppressing = phase {
                // Preserve the original boundary reason while waiting for release.
            } else {
                phase = .suppressing(.inputUnavailable)
            }
            return shouldCancel ? .cancelAndIgnore : .ignore
        }

        switch phase {
        case .ready:
            guard activeContactCount >= max(1, startThreshold) else {
                return .forward
            }
            guard authorizeStart() else {
                phase = .suppressing(.pointerDenied)
                return .ignore
            }
            phase = .forwarding
            return .forward

        case .forwarding:
            if activeContactCount == 0 {
                phase = .ready
            }
            return .forward

        case .suppressing:
            if activeContactCount == 0 {
                phase = .ready
            }
            return .ignore
        }
    }

    package mutating func retire(_ boundary: Boundary, activeContactCount: Int) {
        if activeContactCount == 0 {
            phase = .ready
        } else {
            phase = .suppressing(.boundary(boundary))
        }
    }
}
