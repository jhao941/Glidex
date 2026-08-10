import Foundation

package struct OverlayWindowOrderingState: Sendable {
    package struct Presentation: Equatable, Sendable {
        package let generation: UInt64
        package let hostWindowNumber: Int?
        package let hostOwnerPID: pid_t
    }

    package enum Ordering: Equatable, Sendable {
        case floating
        case above(Int)
    }

    package private(set) var current: Presentation?
    private var generation: UInt64 = 0

    package init() {}

    @discardableResult
    package mutating func present(
        hostWindowNumber: Int?,
        hostOwnerPID: pid_t
    ) -> Presentation {
        generation &+= 1
        let presentation = Presentation(
            generation: generation,
            hostWindowNumber: hostWindowNumber,
            hostOwnerPID: hostOwnerPID
        )
        current = presentation
        return presentation
    }

    package mutating func hide() {
        current = nil
    }

    package func currentPresentation(forHostOwnerPID hostOwnerPID: pid_t) -> Presentation? {
        guard let current, current.hostOwnerPID == hostOwnerPID else { return nil }
        return current
    }

    package func ordering(
        for presentation: Presentation,
        followsHostOcclusion: Bool
    ) -> Ordering? {
        // Workspace callbacks can outlive both hide() and the presentation that scheduled them.
        guard current == presentation else { return nil }
        guard followsHostOcclusion, let hostWindowNumber = presentation.hostWindowNumber else {
            return .floating
        }
        return .above(hostWindowNumber)
    }
}
