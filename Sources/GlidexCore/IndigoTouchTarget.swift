import Foundation

/// Chooses the Indigo HID target that routes a touch to the Simulator's integrated screen.
///
/// SimulatorKit used to address the main screen with a fixed target. Newer builds address
/// each screen by its ID, and a Simulator only routes the fixed target while something
/// else happens to have registered the legacy service — so touches sent to it are dropped
/// without any error on some boots. Glidex follows whichever scheme the loaded
/// SimulatorKit uses.
enum IndigoTouchTarget {
    enum Source: String, Equatable, Sendable {
        case legacyFixed = "legacy-fixed"
        case integratedScreen = "integrated-screen"
        case assumedScreen = "assumed-screen"
    }

    struct Resolution: Equatable, Sendable {
        let target: UInt32
        let source: Source
    }

    static let legacyMainScreen: UInt32 = 0x32
    static let screenFlag: UInt32 = 0x4000_0000
    /// The integrated screen's ID on every Simulator observed so far; used only when the
    /// device does not report its screens.
    static let assumedIntegratedScreenID: UInt32 = 1

    static func forScreen(id: UInt32) -> UInt32 {
        id | screenFlag
    }

    static func resolve(frameworkUsesLegacyTargets: Bool, integratedScreenID: UInt32?) -> Resolution {
        if frameworkUsesLegacyTargets {
            return Resolution(target: legacyMainScreen, source: .legacyFixed)
        }
        if let integratedScreenID {
            return Resolution(target: forScreen(id: integratedScreenID), source: .integratedScreen)
        }
        return Resolution(target: forScreen(id: assumedIntegratedScreenID), source: .assumedScreen)
    }
}
