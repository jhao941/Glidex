import GlidexCore

// Excludes high-frequency state that the status item never renders, avoiding needless
// NSMenu reconstruction for touch positions and overlay-only indicators.
struct StatusItemRenderProjection: Equatable {
    private struct SimulatorSummary: Equatable {
        let name: String
        let runtime: String
        let udid: String
    }

    private let preferences: GlidexPreferenceValues
    private let status: GlidexRuntimeStatus
    private let targetName: String?
    private let targetUDID: String?
    private let anchorLockState: AnchorLockState
    let presentation: StatusItemPresentation
    private let automationState: CaptureAutomationState
    private let availableSimulators: [SimulatorSummary]

    init(
        snapshot: GlidexAppSnapshot,
        automationState: CaptureAutomationState,
        availableSimulators: [BootedSimulatorRecord]
    ) {
        self.preferences = snapshot.preferences
        self.status = snapshot.status
        self.targetName = snapshot.target?.name
        self.targetUDID = snapshot.target?.udid
        self.anchorLockState = snapshot.anchorLockState
        self.presentation = StatusItemPresentation(snapshot: snapshot)
        self.automationState = automationState
        self.availableSimulators = availableSimulators.map {
            SimulatorSummary(name: $0.name, runtime: $0.runtime, udid: $0.udid)
        }
    }
}
