import Foundation

public extension String {
    /// Simulator UDIDs reach Glidex from `simctl`, the accessibility tree, and stored
    /// preferences, and those three disagree about casing. Every UDID comparison goes
    /// through here so they cannot drift apart.
    func matchesSimulatorUDID(_ other: String) -> Bool {
        caseInsensitiveCompare(other) == .orderedSame
    }
}

/// What a gesture recording or replay is pinned to: one device at one orientation.
///
/// Automation is scaled to that pair — events are normalized against the source screen
/// and re-scaled to the target screen — so a change in either half invalidates a run in
/// progress. Everything else a `SimulatorTarget` carries (display name, runtime version,
/// device type) can change underneath a replay without affecting it.
public struct SimulatorAutomationTarget: Equatable, Sendable {
    public let normalizedUDID: String
    public let pointSize: SimulatorPointSize

    public init(_ target: SimulatorTarget) {
        normalizedUDID = target.udid.lowercased()
        pointSize = target.pointSize
    }

    /// Whether automation admitted against `current` can keep running against `next`.
    /// A nil `current` means nothing is attached yet, so there is nothing to invalidate.
    public static func canContinue(
        from current: SimulatorTarget?,
        to next: SimulatorTarget
    ) -> Bool {
        guard let current else { return true }
        return SimulatorAutomationTarget(current) == SimulatorAutomationTarget(next)
    }
}
