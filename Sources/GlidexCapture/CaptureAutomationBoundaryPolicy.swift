import GlidexCore

struct CaptureAutomationTargetIdentity: Equatable {
    let normalizedUDID: String
    let pointSize: SimulatorPointSize

    init(_ target: SimulatorTarget) {
        normalizedUDID = target.udid.lowercased()
        pointSize = target.pointSize
    }
}

enum CaptureAutomationBoundaryPolicy {
    static func requiresCancellation(
        from currentTarget: SimulatorTarget?,
        to nextTarget: SimulatorTarget
    ) -> Bool {
        guard let currentTarget else { return false }
        return CaptureAutomationTargetIdentity(currentTarget) !=
            CaptureAutomationTargetIdentity(nextTarget)
    }
}
