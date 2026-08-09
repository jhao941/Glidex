import Testing
@testable import GlidexCore

@Suite("Raw touch admission machine")
struct RawTouchAdmissionMachineTests {
    @Test("non-empty release frame ends a forwarded sequence")
    func nonEmptyReleaseEndsForwarding() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
        #expect(machine.phase == .forwarding)
        #expect(machine.consume(frame(2, states: [7, 7]), inputAvailable: true, startThreshold: 2) { true } == .forward)
        #expect(machine.phase == .ready)
    }

    @Test("suppressed sequence becomes ready on a non-empty release frame")
    func nonEmptyReleaseEndsSuppression() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) { false } == .ignore)
        #expect(machine.phase == .suppressing(.pointerDenied))
        #expect(machine.consume(frame(2, states: [7, 7]), inputAvailable: true, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .ready)
    }

    @Test("retiring while idle does not discard the next gesture")
    func idleRetirementKeepsMachineReady() {
        var machine = RawTouchAdmissionMachine()

        machine.retire(.geometryChanged, activeContactCount: 0)

        #expect(machine.phase == .ready)
        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
    }

    @Test("retiring an active sequence suppresses frames until release")
    func activeRetirementWaitsForRelease() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
        machine.retire(.displayHostChanged, activeContactCount: 2)

        #expect(machine.phase == .suppressing(.boundary(.displayHostChanged)))
        #expect(machine.consume(frame(2, states: [7, 4]), inputAvailable: true, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .suppressing(.boundary(.displayHostChanged)))
        #expect(machine.consume(frame(3, states: [7, 7]), inputAvailable: true, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .ready)
        #expect(machine.consume(frame(4, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
    }

    @Test("retiring during a below-threshold lead-in still waits for release")
    func leadInRetirementWaitsForRelease() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
        #expect(machine.phase == .ready)

        machine.retire(.inputModeChanged, activeContactCount: 1)

        #expect(machine.phase == .suppressing(.boundary(.inputModeChanged)))
        var authorizationChecks = 0
        #expect(machine.consume(frame(2, states: [4]), inputAvailable: true, startThreshold: 1) {
            authorizationChecks += 1
            return true
        } == .ignore)
        #expect(authorizationChecks == 0)
        #expect(machine.consume(frame(3, states: [7]), inputAvailable: true, startThreshold: 1) { true } == .ignore)
        #expect(machine.phase == .ready)
        #expect(machine.consume(frame(4, states: [4]), inputAvailable: true, startThreshold: 1) { true } == .forward)
    }

    @Test("input becoming unavailable cancels a forwarded sequence")
    func unavailableInputCancelsForwarding() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
        #expect(machine.consume(frame(2, states: [4, 4]), inputAvailable: false, startThreshold: 2) { true } == .cancelAndIgnore)
        #expect(machine.phase == .suppressing(.inputUnavailable))
        #expect(machine.consume(frame(3, states: [7, 7]), inputAvailable: false, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .ready)
    }

    @Test("input unavailable for a complete sequence leaves the next sequence fresh")
    func unavailableSequenceDoesNotLeakAdmission() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: false, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .suppressing(.inputUnavailable))
        #expect(machine.consume(frame(2, states: [7, 7]), inputAvailable: false, startThreshold: 2) { true } == .ignore)
        #expect(machine.phase == .ready)
        #expect(machine.consume(frame(3, states: [4, 4]), inputAvailable: true, startThreshold: 2) { true } == .forward)
    }

    @Test("pointer authorization remains fixed until every contact releases")
    func pointerDecisionIsPerPhysicalSequence() {
        var machine = RawTouchAdmissionMachine()
        var authorizationChecks = 0

        #expect(machine.consume(frame(1, states: [4, 4]), inputAvailable: true, startThreshold: 2) {
            authorizationChecks += 1
            return false
        } == .ignore)
        #expect(machine.consume(frame(2, states: [4, 4]), inputAvailable: true, startThreshold: 2) {
            authorizationChecks += 1
            return true
        } == .ignore)
        #expect(authorizationChecks == 1)
        #expect(machine.consume(frame(3, states: [7, 7]), inputAvailable: true, startThreshold: 2) { true } == .ignore)
        #expect(machine.consume(frame(4, states: [4, 4]), inputAvailable: true, startThreshold: 2) {
            authorizationChecks += 1
            return true
        } == .forward)
        #expect(authorizationChecks == 2)
    }

    @Test("stream stop preserves a known-active release barrier")
    func streamStopPreservesActiveBarrier() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [4]), inputAvailable: true, startThreshold: 1) { true } == .forward)
        machine.retire(.streamStopped, activeContactCount: 1)

        #expect(machine.phase == .suppressing(.boundary(.streamStopped)))
        #expect(machine.consume(frame(2, states: [4]), inputAvailable: true, startThreshold: 1) { true } == .ignore)
        #expect(machine.consume(frame(3, states: [7]), inputAvailable: true, startThreshold: 1) { true } == .ignore)
        #expect(machine.phase == .ready)
    }

    @Test("stream stop while physically idle keeps the machine ready")
    func streamStopWhileIdleStaysReady() {
        var machine = RawTouchAdmissionMachine()

        #expect(machine.consume(frame(1, states: [7]), inputAvailable: true, startThreshold: 1) { true } == .forward)
        machine.retire(.streamStopped, activeContactCount: 0)

        #expect(machine.phase == .ready)
        #expect(machine.consume(frame(2, states: [4]), inputAvailable: true, startThreshold: 1) { true } == .forward)
    }

    @Test("contacts below the mode threshold are forwarded without starting admission")
    func belowThresholdIsForwarded() {
        var machine = RawTouchAdmissionMachine()
        var authorizationChecks = 0

        #expect(machine.consume(frame(1, states: [4]), inputAvailable: true, startThreshold: 2) {
            authorizationChecks += 1
            return true
        } == .forward)
        #expect(machine.phase == .ready)
        #expect(authorizationChecks == 0)
    }

    private func frame(_ number: Int32, states: [Int32]) -> RawTouchFrame {
        RawTouchFrame(
            timestamp: Double(number) * 0.01,
            frame: number,
            contacts: states.enumerated().map { index, state in
                RawTouchContact(
                    identifier: Int32(index + 1),
                    state: state,
                    normalizedPosition: NormalizedTouchPoint(x: 0.4 + Double(index) * 0.1, y: 0.5),
                    normalizedVelocity: .zero,
                    size: 1
                )
            }
        )
    }
}
