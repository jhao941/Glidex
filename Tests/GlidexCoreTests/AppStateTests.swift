import Foundation
import Testing
@testable import GlidexCore

@Suite("Glidex app state")
@MainActor
struct AppStateTests {
    @Test("startup is enabled and waits in Navigate")
    func startupPolicy() {
        let state = GlidexAppState()
        #expect(state.snapshot.preferences.isEnabled)
        #expect(state.snapshot.preferences.inputMode == .navigate)
        #expect(state.snapshot.preferences.requiresPointerOverSimulator)
        #expect(state.snapshot.preferences.simulatorTargetingMode == .followFocus)
        #expect(state.snapshot.status == .waiting("Looking for Simulator"))
    }

    @Test("targeting can pin a device and return to following focus")
    func targetingMode() {
        let state = GlidexAppState()
        state.pinSimulator(udid: "SIM-1")
        #expect(state.snapshot.preferences.simulatorTargetingMode == .pinned)
        #expect(state.snapshot.preferences.pinnedSimulatorUDID == "SIM-1")

        state.followFocusedSimulator()
        #expect(state.snapshot.preferences.simulatorTargetingMode == .followFocus)
        #expect(state.snapshot.preferences.pinnedSimulatorUDID == nil)
    }

    @Test("pointer requirement can be disabled")
    func pointerRequirement() {
        let state = GlidexAppState()
        state.setRequiresPointerOverSimulator(false)
        #expect(!state.snapshot.preferences.requiresPointerOverSimulator)
    }

    @Test("disabling pauses and enabling returns to waiting")
    func enabledTransitions() {
        let state = GlidexAppState()
        state.transition(to: .active)
        state.setEnabled(false)
        #expect(state.snapshot.status == .paused)
        #expect(!state.snapshot.acceptsInput)
        state.setEnabled(true)
        #expect(state.snapshot.status == .waiting("Looking for Simulator"))
    }

    @Test("Disabled input mode is normalized to Navigate")
    func disabledCompatibility() {
        let state = GlidexAppState()
        state.setInputMode(.disabled)
        #expect(state.snapshot.preferences.inputMode == .navigate)
    }

    @Test("Direct Touch does not expose anchor locking")
    func directTouchAnchorPolicy() {
        let state = GlidexAppState()
        state.setInputMode(.directTouch)
        #expect(state.snapshot.preferences.inputMode == .directTouch)
        #expect(state.snapshot.anchorLockState == .unavailable)
        state.setAnchorLocked(true)
        #expect(!state.snapshot.preferences.prefersAnchorLocked)
    }

    @Test("Direct Touch admits raw input from the first contact")
    func directTouchAdmissionThreshold() {
        #expect(CaptureInputMode.directTouch.rawInputStartContactCount == 1)
        #expect(CaptureInputMode.navigate.rawInputStartContactCount == 2)
        #expect(CaptureInputMode.point.rawInputStartContactCount == 2)
        #expect(CaptureInputMode.edge.rawInputStartContactCount == 2)
    }

    @Test("Direct Touch shortcut restores the previous input mode")
    func directTouchShortcutRestoresPreviousMode() {
        let state = GlidexAppState()
        state.setInputMode(.edge)

        state.toggleDirectTouchMode()
        #expect(state.snapshot.preferences.inputMode == .directTouch)

        state.toggleDirectTouchMode()
        #expect(state.snapshot.preferences.inputMode == .edge)
    }

    @Test("Direct Touch restored at launch falls back to Navigate")
    func restoredDirectTouchShortcutFallsBackToNavigate() {
        let state = GlidexAppState(snapshot: GlidexAppSnapshot(
            preferences: GlidexPreferenceValues(inputMode: .directTouch)
        ))

        state.toggleDirectTouchMode()
        #expect(state.snapshot.preferences.inputMode == .navigate)
    }

    @Test("errors retain a specific recovery reason")
    func errorState() {
        let state = GlidexAppState()
        state.transition(to: .error(.ambiguousTarget))
        #expect(state.snapshot.status == .error(.ambiguousTarget))
    }

    @Test("identical state changes are not rebroadcast")
    func identicalStateIsQuiet() {
        let state = GlidexAppState()
        var observations = 0
        _ = state.observe { _ in observations += 1 }

        state.transition(to: .waiting("Looking for Simulator"))
        state.setInputMode(.navigate)

        #expect(observations == 1)
    }

    @Test("observers receive changes in registration order")
    func observerRegistrationOrder() {
        let state = GlidexAppState()
        var deliveries: [String] = []
        _ = state.observe { _ in deliveries.append("A") }
        _ = state.observe { _ in deliveries.append("B") }
        _ = state.observe { _ in deliveries.append("C") }
        deliveries.removeAll()

        state.transition(to: .connecting)

        #expect(deliveries == ["A", "B", "C"])
    }

    @Test("nested changes are delivered FIFO without recursive callbacks")
    func nestedChangesAreFIFO() {
        let state = GlidexAppState()
        var deliveries: [String] = []
        var callbackDepth = 0
        var maximumCallbackDepth = 0

        _ = state.observe { snapshot in
            guard snapshot.status != .waiting("Looking for Simulator") else { return }
            callbackDepth += 1
            maximumCallbackDepth = max(maximumCallbackDepth, callbackDepth)
            defer { callbackDepth -= 1 }
            deliveries.append("A:\(snapshot.status.title)")
            if snapshot.status == .connecting {
                state.transition(to: .active)
            }
        }
        _ = state.observe { snapshot in
            guard snapshot.status != .waiting("Looking for Simulator") else { return }
            callbackDepth += 1
            maximumCallbackDepth = max(maximumCallbackDepth, callbackDepth)
            defer { callbackDepth -= 1 }
            deliveries.append("B:\(snapshot.status.title)")
        }

        state.transition(to: .connecting)

        #expect(deliveries == ["A:Connecting", "B:Connecting", "A:Active", "B:Active"])
        #expect(maximumCallbackDepth == 1)
    }

    @Test("an initial observer callback queues changes without recursive delivery")
    func initialCallbackQueuesChanges() {
        let state = GlidexAppState()
        var receivedStatuses: [GlidexRuntimeStatus] = []
        var callbackDepth = 0
        var maximumCallbackDepth = 0

        _ = state.observe { snapshot in
            callbackDepth += 1
            maximumCallbackDepth = max(maximumCallbackDepth, callbackDepth)
            defer { callbackDepth -= 1 }
            receivedStatuses.append(snapshot.status)
            if snapshot.status == .waiting("Looking for Simulator") {
                state.transition(to: .connecting)
            }
        }

        #expect(receivedStatuses == [.waiting("Looking for Simulator"), .connecting])
        #expect(maximumCallbackDepth == 1)
    }

    @Test("removing an observer during delivery takes effect immediately")
    func removalDuringDelivery() {
        let state = GlidexAppState()
        var deliveries: [String] = []
        var observerToRemove: UUID?
        _ = state.observe { snapshot in
            guard snapshot.status == .connecting else { return }
            deliveries.append("A")
            if let observerToRemove {
                state.removeObserver(observerToRemove)
            }
        }
        observerToRemove = state.observe { snapshot in
            guard snapshot.status == .connecting else { return }
            deliveries.append("B")
        }

        state.transition(to: .connecting)

        #expect(deliveries == ["A"])
    }

    @Test("an observer can remove itself during delivery")
    func selfRemovalDuringDelivery() {
        let state = GlidexAppState()
        var receivedStatuses: [GlidexRuntimeStatus] = []
        var observerID: UUID?
        observerID = state.observe { snapshot in
            guard snapshot.status != .waiting("Looking for Simulator") else { return }
            receivedStatuses.append(snapshot.status)
            if let observerID {
                state.removeObserver(observerID)
            }
        }

        state.transition(to: .connecting)
        state.transition(to: .active)

        #expect(receivedStatuses == [.connecting])
    }

    @Test("an observer added while a change is pending receives the current state once")
    func observerAddedDuringPendingChange() {
        let state = GlidexAppState()
        var addedObserverStatuses: [GlidexRuntimeStatus] = []
        _ = state.observe { snapshot in
            guard snapshot.status == .connecting else { return }
            state.transition(to: .active)
            _ = state.observe { addedObserverStatuses.append($0.status) }
        }
        _ = state.observe { _ in }

        state.transition(to: .connecting)

        #expect(addedObserverStatuses == [.active])
    }
}
