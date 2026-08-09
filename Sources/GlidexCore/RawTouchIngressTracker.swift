import Foundation

/// Linearizes off-main raw callbacks with input boundaries handled on the main actor.
package final class RawTouchIngressTracker: @unchecked Sendable {
    package struct Observation: Equatable, Sendable {
        fileprivate let generation: Int
        fileprivate let epoch: UInt64
    }

    package struct Fence: Equatable, Sendable {
        package let activeContactCount: Int
    }

    private let lock = NSLock()
    private var streamGeneration: Int?
    private var epoch: UInt64 = 0
    private var activeContactCount = 0

    package init() {}

    package func beginStream(generation: Int) {
        lock.lock()
        defer { lock.unlock() }
        // Fail closed across an unobservable stream gap: this prevents adopting a held gesture,
        // at the cost of suppressing one sequence if the release happened while stopped.
        epoch &+= 1
        streamGeneration = generation
    }

    package func observe(_ frame: RawTouchFrame, generation: Int) -> Observation? {
        lock.lock()
        defer { lock.unlock() }
        guard streamGeneration == generation else { return nil }
        activeContactCount = frame.contacts.lazy.filter(\.isActive).count
        return Observation(generation: generation, epoch: epoch)
    }

    package func isCurrent(_ observation: Observation) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return streamGeneration == observation.generation && epoch == observation.epoch
    }

    package func fence() -> Fence {
        lock.lock()
        defer { lock.unlock() }
        epoch &+= 1
        return Fence(activeContactCount: activeContactCount)
    }

    package func endStream(generation: Int) -> Fence {
        lock.lock()
        defer { lock.unlock() }
        if streamGeneration == generation {
            epoch &+= 1
            streamGeneration = nil
        }
        return Fence(activeContactCount: activeContactCount)
    }
}
