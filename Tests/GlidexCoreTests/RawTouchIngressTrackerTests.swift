import Testing
@testable import GlidexCore

@Suite("Raw touch ingress tracker")
struct RawTouchIngressTrackerTests {
    @Test("a boundary invalidates frames that are still queued for delivery")
    func boundaryInvalidatesQueuedFrames() throws {
        let tracker = RawTouchIngressTracker()
        tracker.beginStream(generation: 1)

        let queued = try #require(tracker.observe(frame(1, states: [4]), generation: 1))
        let fence = tracker.fence()

        #expect(fence.activeContactCount == 1)
        #expect(!tracker.isCurrent(queued))

        let afterBoundary = try #require(tracker.observe(frame(2, states: [4]), generation: 1))
        #expect(tracker.isCurrent(afterBoundary))
        _ = tracker.fence()
        #expect(!tracker.isCurrent(afterBoundary))
    }

    @Test("a release observed before the boundary clears the physical count")
    func releaseBeforeBoundaryClearsPhysicalCount() throws {
        let tracker = RawTouchIngressTracker()
        tracker.beginStream(generation: 1)

        _ = try #require(tracker.observe(frame(1, states: [4]), generation: 1))
        let release = try #require(tracker.observe(frame(2, states: [7]), generation: 1))
        let fence = tracker.fence()

        #expect(fence.activeContactCount == 0)
        #expect(!tracker.isCurrent(release))
    }

    @Test("ending a stream rejects queued and late frames from its generation")
    func endingStreamRejectsOldGeneration() throws {
        let tracker = RawTouchIngressTracker()
        tracker.beginStream(generation: 1)

        let queued = try #require(tracker.observe(frame(1, states: [4]), generation: 1))
        let fence = tracker.endStream(generation: 1)

        #expect(fence.activeContactCount == 1)
        #expect(!tracker.isCurrent(queued))
        #expect(tracker.observe(frame(2, states: [7]), generation: 1) == nil)

        tracker.beginStream(generation: 2)
        #expect(tracker.fence().activeContactCount == 1)

        let next = try #require(tracker.observe(frame(3, states: [4]), generation: 2))
        #expect(tracker.isCurrent(next))
        #expect(tracker.observe(frame(4, states: [7]), generation: 1) == nil)
        #expect(tracker.fence().activeContactCount == 1)
    }

    @Test("a stale stream end cannot invalidate the current generation")
    func staleEndDoesNotInvalidateCurrentGeneration() throws {
        let tracker = RawTouchIngressTracker()
        tracker.beginStream(generation: 1)
        let old = try #require(tracker.observe(frame(1, states: [4]), generation: 1))

        tracker.beginStream(generation: 2)
        #expect(!tracker.isCurrent(old))
        let current = try #require(tracker.observe(frame(2, states: [4]), generation: 2))

        _ = tracker.endStream(generation: 1)

        #expect(tracker.isCurrent(current))
    }

    private func frame(_ number: Int32, states: [Int32]) -> RawTouchFrame {
        RawTouchFrame(
            timestamp: Double(number) * 0.01,
            frame: number,
            contacts: states.enumerated().map { index, state in
                RawTouchContact(
                    identifier: Int32(index + 1),
                    state: state,
                    normalizedPosition: NormalizedTouchPoint(x: 0.4, y: 0.5),
                    normalizedVelocity: .zero,
                    size: 1
                )
            }
        )
    }
}
