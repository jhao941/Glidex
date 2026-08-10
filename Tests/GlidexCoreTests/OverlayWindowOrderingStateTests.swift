import Testing
@testable import GlidexCore

@Suite("Overlay window ordering state")
struct OverlayWindowOrderingStateTests {
    @Test("hiding clears the host and invalidates its delayed callbacks")
    func hideInvalidatesPresentation() {
        var state = OverlayWindowOrderingState()
        let presentation = state.present(hostWindowNumber: 42, hostOwnerPID: 100)

        state.hide()

        #expect(state.current == nil)
        #expect(state.currentPresentation(forHostOwnerPID: 100) == nil)
        #expect(state.ordering(for: presentation, followsHostOcclusion: true) == nil)
    }

    @Test("showing again invalidates callbacks from the previous presentation")
    func nextPresentationInvalidatesPreviousCallbacks() {
        var state = OverlayWindowOrderingState()
        let first = state.present(hostWindowNumber: 10, hostOwnerPID: 100)
        state.hide()
        let second = state.present(hostWindowNumber: 10, hostOwnerPID: 100)

        #expect(first.generation != second.generation)
        #expect(state.ordering(for: first, followsHostOcclusion: true) == nil)
        #expect(state.ordering(for: second, followsHostOcclusion: true) == .above(10))
        #expect(state.currentPresentation(forHostOwnerPID: 100) == second)
    }

    @Test("repeated shows with the same host still create distinct presentations")
    func repeatedShowAdvancesGeneration() {
        var state = OverlayWindowOrderingState()
        let first = state.present(hostWindowNumber: 10, hostOwnerPID: 100)
        let second = state.present(hostWindowNumber: 10, hostOwnerPID: 100)

        #expect(first.generation != second.generation)
        #expect(state.ordering(for: first, followsHostOcclusion: false) == nil)
        #expect(state.ordering(for: second, followsHostOcclusion: false) == .floating)
    }

    @Test("the next presentation replaces both host identifiers")
    func nextPresentationReplacesHost() {
        var state = OverlayWindowOrderingState()
        _ = state.present(hostWindowNumber: 10, hostOwnerPID: 100)
        let current = state.present(hostWindowNumber: 20, hostOwnerPID: 200)

        #expect(state.currentPresentation(forHostOwnerPID: 100) == nil)
        #expect(state.currentPresentation(forHostOwnerPID: 200) == current)
        #expect(state.ordering(for: current, followsHostOcclusion: true) == .above(20))
    }

    @Test("host occlusion selects relative ordering with a floating fallback")
    func orderingPolicy() {
        var state = OverlayWindowOrderingState()
        let hosted = state.present(hostWindowNumber: 42, hostOwnerPID: 100)

        #expect(state.ordering(for: hosted, followsHostOcclusion: true) == .above(42))
        #expect(state.ordering(for: hosted, followsHostOcclusion: false) == .floating)

        let hostWithoutWindowNumber = state.present(hostWindowNumber: nil, hostOwnerPID: 200)
        #expect(state.ordering(for: hostWithoutWindowNumber, followsHostOcclusion: true) == .floating)
    }
}
