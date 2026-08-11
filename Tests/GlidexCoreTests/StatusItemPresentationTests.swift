import GlidexCore
import Testing

@Suite("Status item presentation")
struct StatusItemPresentationTests {
    @Test("menu bar symbols use macOS template rendering")
    func templateRendering() {
        #expect(StatusItemPresentation(snapshot: GlidexAppSnapshot()).usesTemplateImage)
    }
    @Test("runtime states use distinguishable symbols")
    func distinctSymbols() {
        let statuses: [GlidexRuntimeStatus] = [
            .active,
            .waiting("test"),
            .connecting,
            .paused,
            .error(.ambiguousTarget),
        ]
        let symbols = statuses.map {
            StatusItemPresentation(snapshot: GlidexAppSnapshot(status: $0)).symbolName
        }

        #expect(Set(symbols).count == statuses.count)
    }

    @Test("Option feedback projects inactive outside and active states")
    func optionFeedback() {
        let inactive = StatusItemPresentation(snapshot: GlidexAppSnapshot(status: .active))
        let outside = StatusItemPresentation(snapshot: GlidexAppSnapshot(
            status: .active,
            optionAnchorAvailability: .outsideSimulator
        ))
        let active = StatusItemPresentation(snapshot: GlidexAppSnapshot(
            status: .active,
            optionAnchorAvailability: .available(SimulatorPoint(x: 20, y: 30))
        ))

        #expect(inactive.optionAnchorStatus == nil)
        #expect(outside.optionAnchorStatus == .pointerOutsideSimulator)
        #expect(active.optionAnchorStatus == .activeAtPointer)
    }

    @Test("Option feedback is unavailable while the app is not active")
    func unavailableOptionFeedback() {
        let presentation = StatusItemPresentation(snapshot: GlidexAppSnapshot(
            status: .paused,
            optionAnchorAvailability: .available(SimulatorPoint(x: 20, y: 30))
        ))

        #expect(presentation.optionAnchorStatus == .unavailable)
    }

    @Test("Option feedback is hidden outside Navigate mode")
    func nonNavigateModesHideOptionFeedback() {
        let modes: [CaptureInputMode] = [.directTouch, .point, .edge]

        for mode in modes {
            let presentation = StatusItemPresentation(snapshot: GlidexAppSnapshot(
                preferences: GlidexPreferenceValues(inputMode: mode),
                status: .active,
                optionAnchorAvailability: .outsideSimulator
            ))
            #expect(presentation.optionAnchorStatus == nil)
        }
    }
}
