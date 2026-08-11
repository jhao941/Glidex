import CoreGraphics
import GlidexCore

/// The user's manual alignment of the overlay over a Simulator screen, persisted per
/// display host + device + geometry.
///
/// The accessibility frame Glidex reads is not always where the screen actually is — window
/// chrome, bezel art, and scaling all shift it — so the user can nudge the overlay and have
/// that correction reapplied whenever the same display comes back.
@MainActor
final class OverlayCalibration {
    /// Everything a failed device switch has to put back. `applyingProfile` mutates the
    /// adjustment as a side effect of reading geometry, so a caller that may roll back
    /// takes one of these first.
    struct Checkpoint {
        fileprivate let adjustment: OverlayFrameAdjustment
        fileprivate let profileKey: CalibrationProfileKey?
    }

    private let store: CalibrationProfileStore
    private var adjustment = OverlayFrameAdjustment()
    private var profileKey: CalibrationProfileKey?
    private var lastTrackedFrame: CGRect?

    init(store: CalibrationProfileStore = CalibrationProfileStore()) {
        self.store = store
    }

    /// The adjusted desktop frame for a tracked display, loading that display's saved
    /// profile when the identity behind the frame changes.
    func adjustedFrame(
        for tracked: SimulatorWindowTracker.Target,
        nativeTarget: SimulatorTarget
    ) -> CGRect {
        let key = CalibrationProfileKey(
            hostKind: tracked.descriptor.hostKind,
            deviceUDID: nativeTarget.udid,
            displayFrame: tracked.frame,
            nativeSize: nativeTarget.pointSize
        )
        if profileKey != key {
            profileKey = key
            adjustment = store.adjustment(for: key) ?? OverlayFrameAdjustment()
        }
        return adjustment.applying(to: tracked.frame)
    }

    /// Records the unadjusted frame the tracker reported, which `commit` measures against.
    func trackDisplayFrame(_ frame: CGRect) {
        lastTrackedFrame = frame
    }

    /// Saves where the user left the overlay, as an offset from the tracked frame.
    func commit(adjustedFrame: CGRect) {
        guard let lastTrackedFrame else { return }
        adjustment = OverlayFrameAdjustment(base: lastTrackedFrame, adjusted: adjustedFrame)
        if let profileKey {
            store.save(adjustment, for: profileKey)
        }
    }

    /// Forgets which display is loaded without discarding the adjustment, so the next
    /// `adjustedFrame(for:nativeTarget:)` reloads a profile even for the same geometry.
    func invalidateProfile() {
        profileKey = nil
    }

    func reset() {
        adjustment = OverlayFrameAdjustment()
        profileKey = nil
        lastTrackedFrame = nil
    }

    func checkpoint() -> Checkpoint {
        Checkpoint(adjustment: adjustment, profileKey: profileKey)
    }

    func restore(_ checkpoint: Checkpoint) {
        adjustment = checkpoint.adjustment
        profileKey = checkpoint.profileKey
    }
}
