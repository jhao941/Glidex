import Testing
@testable import GlidexCore

@Suite("Indigo touch target")
struct IndigoTouchTargetTests {
    @Test("a SimulatorKit that still uses fixed targets keeps the legacy main-screen target")
    func legacyFrameworkKeepsFixedTarget() {
        let withScreen = IndigoTouchTarget.resolve(frameworkUsesLegacyTargets: true, integratedScreenID: 1)
        let withoutScreen = IndigoTouchTarget.resolve(frameworkUsesLegacyTargets: true, integratedScreenID: nil)

        #expect(withScreen == .init(target: 0x32, source: .legacyFixed))
        #expect(withoutScreen == .init(target: 0x32, source: .legacyFixed))
    }

    @Test("a SimulatorKit that addresses screens by ID targets the integrated screen")
    func screenAddressedFrameworkUsesIntegratedScreen() {
        #expect(
            IndigoTouchTarget.resolve(frameworkUsesLegacyTargets: false, integratedScreenID: 1)
                == .init(target: 0x4000_0001, source: .integratedScreen)
        )
        #expect(
            IndigoTouchTarget.resolve(frameworkUsesLegacyTargets: false, integratedScreenID: 7)
                == .init(target: 0x4000_0007, source: .integratedScreen)
        )
    }

    @Test("a device that does not report its screens falls back to the usual integrated screen ID")
    func unreportedScreenAssumesFirstScreen() {
        #expect(
            IndigoTouchTarget.resolve(frameworkUsesLegacyTargets: false, integratedScreenID: nil)
                == .init(target: 0x4000_0001, source: .assumedScreen)
        )
    }
}
