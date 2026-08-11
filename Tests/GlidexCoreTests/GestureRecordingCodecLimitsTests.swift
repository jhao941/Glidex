import Foundation
import Testing
@testable import GlidexCore

@Suite("Gesture recording codec limits")
struct GestureRecordingCodecLimitsTests {
    @Test("standard resource budgets stay aligned with replay")
    func standardLimits() {
        #expect(GestureRecordingLimits.standard.maximumEncodedByteCount == 64 * 1_024 * 1_024)
        #expect(GestureRecordingLimits.standard.maximumEventCount == 100_000)
        #expect(GestureRecordingLimits.standard.maximumDirectTouchContactCount == 10)
        #expect(GestureRecordingLimits.standard.maximumGestureContactCount == 2)
    }

    @Test("event count is validated before encoding")
    func eventLimit() throws {
        let limits = limits(maximumEventCount: 2)
        let accepted = recording(events: events(times: [0, 1]))
        let rejected = recording(events: events(times: [0, 0.5, 1]))

        _ = try GestureRecordingCodec.encode(accepted, limits: limits)
        #expect(throws: GestureRecordingError.eventLimitExceeded(maximum: 2)) {
            try GestureRecordingCodec.encode(rejected, limits: limits)
        }
    }

    @Test("decoder stops before an event beyond the configured limit")
    func eventDecodeLimitIsEarly() throws {
        let value = recording(events: events(times: [0, 1]))
        var object = try #require(
            JSONSerialization.jsonObject(
                with: GestureRecordingCodec.encoder().encode(value)
            ) as? [String: Any]
        )
        var encodedEvents = try #require(object["events"] as? [[String: Any]])
        encodedEvents.append(["malformed": true])
        object["events"] = encodedEvents
        let data = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: GestureRecordingError.eventLimitExceeded(maximum: 2)) {
            try GestureRecordingCodec.decode(data, limits: limits(maximumEventCount: 2))
        }
    }

    @Test("contact budgets depend on the recorded intent")
    func contactLimits() throws {
        let directTouchAtLimit = recording(events: events(
            times: [0, 1],
            intent: .directTouch,
            contacts: contacts(count: 10)
        ))
        let directTouchOverLimit = recording(events: events(
            times: [0, 1],
            intent: .directTouch,
            contacts: contacts(count: 11)
        ))
        let gestureAtLimit = recording(events: events(
            times: [0, 1],
            intent: .navigate,
            contacts: contacts(count: 2)
        ))
        let gestureOverLimit = recording(events: events(
            times: [0, 1],
            intent: .navigate,
            contacts: contacts(count: 3)
        ))

        _ = try GestureRecordingCodec.encode(directTouchAtLimit)
        _ = try GestureRecordingCodec.encode(gestureAtLimit)
        #expect(throws: GestureRecordingError.contactLimitExceeded(event: 0, maximum: 10)) {
            try GestureRecordingCodec.encode(directTouchOverLimit)
        }
        #expect(throws: GestureRecordingError.contactLimitExceeded(event: 0, maximum: 2)) {
            try GestureRecordingCodec.encode(gestureOverLimit)
        }
    }

    @Test("decoder stops before a contact beyond the configured limit")
    func contactDecodeLimitIsEarly() throws {
        let value = recording(events: events(times: [0, 1]))
        var object = try #require(
            JSONSerialization.jsonObject(
                with: GestureRecordingCodec.encoder().encode(value)
            ) as? [String: Any]
        )
        var encodedEvents = try #require(object["events"] as? [[String: Any]])
        var firstEvent = encodedEvents[0]
        var encodedContacts = try #require(firstEvent["contacts"] as? [[String: Any]])
        encodedContacts.append(["malformed": true])
        firstEvent["contacts"] = encodedContacts
        encodedEvents[0] = firstEvent
        object["events"] = encodedEvents
        let data = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: GestureRecordingError.contactLimitExceeded(event: 0, maximum: 1)) {
            try GestureRecordingCodec.decode(
                data,
                limits: limits(maximumDirectTouchContactCount: 1)
            )
        }
    }

    @Test("event times must be finite, nonnegative, and monotonic")
    func eventTimes() throws {
        _ = try GestureRecordingCodec.encode(recording(events: events(times: [0, 7_200])))

        for invalidTime in [Double.nan, .infinity, -.infinity, -0.1] {
            #expect(throws: GestureRecordingError.invalidEvent(1)) {
                try GestureRecordingCodec.encode(recording(events: events(times: [0, invalidTime])))
            }
        }

        #expect(throws: GestureRecordingError.invalidEvent(2)) {
            try GestureRecordingCodec.encode(recording(events: events(times: [0, 1, 0.5])))
        }
    }

    @Test("source screen dimensions must be finite and positive")
    func sourceScreenDimensions() {
        for invalidWidth in [Double.nan, .infinity, -.infinity, 0, -1] {
            let value = GestureRecording(
                name: "Invalid Screen",
                recordedAt: Date(timeIntervalSince1970: 600),
                sourceScreen: RecordingScreen(width: invalidWidth, height: 200),
                events: []
            )
            #expect(throws: GestureRecordingError.invalidSourceScreen) {
                try GestureRecordingCodec.encode(value)
            }
        }
    }

    @Test("contact identifiers must be unique within an event")
    func duplicateContactIdentifiers() {
        let duplicateContacts = [
            RecordedTouchContact(id: 1, x: 0.25, y: 0.5),
            RecordedTouchContact(id: 1, x: 0.75, y: 0.5),
        ]
        let value = recording(events: events(
            times: [0, 1],
            contacts: duplicateContacts
        ))

        #expect(throws: GestureRecordingError.invalidEvent(0)) {
            try GestureRecordingCodec.encode(value)
        }
    }

    private func recording(events: [RecordedTouchEvent]) -> GestureRecording {
        GestureRecording(
            name: "Limits",
            recordedAt: Date(timeIntervalSince1970: 600),
            sourceScreen: RecordingScreen(width: 100, height: 200),
            events: events
        )
    }

    private func events(
        times: [TimeInterval],
        intent: GestureIntent = .directTouch,
        contacts: [RecordedTouchContact] = [RecordedTouchContact(id: 1, x: 0.5, y: 0.5)]
    ) -> [RecordedTouchEvent] {
        let gestureID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        return times.enumerated().map { index, time in
            let phase: RecordedTouchPhase
            if index == 0 {
                phase = .begin
            } else if index == times.indices.last {
                phase = .end
            } else {
                phase = .update
            }
            return RecordedTouchEvent(
                time: time,
                gestureID: gestureID,
                phase: phase,
                source: .rawTrackpad,
                intent: intent,
                anchorX: 0.5,
                anchorY: 0.5,
                contacts: contacts
            )
        }
    }

    private func contacts(count: Int) -> [RecordedTouchContact] {
        (0..<count).map { index in
            RecordedTouchContact(
                id: index + 1,
                x: Double(index + 1) / Double(count + 1),
                y: 0.5
            )
        }
    }

    private func limits(
        maximumEventCount: Int = 100_000,
        maximumDirectTouchContactCount: Int = 10
    ) -> GestureRecordingLimits {
        GestureRecordingLimits(
            maximumEncodedByteCount: 4_096,
            maximumEventCount: maximumEventCount,
            maximumDirectTouchContactCount: maximumDirectTouchContactCount,
            maximumGestureContactCount: 2
        )
    }
}
