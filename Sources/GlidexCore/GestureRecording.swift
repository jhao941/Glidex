import CoreGraphics
import Foundation

package struct GestureRecordingLimits: Equatable, Sendable {
    // 64 MiB keeps 100k-event one/two-finger recordings viable while bounding decode work.
    package static let standard = GestureRecordingLimits(
        maximumEncodedByteCount: 64 * 1_024 * 1_024,
        maximumEventCount: 100_000,
        maximumDirectTouchContactCount: DirectTouchContactLimits.maximum,
        maximumGestureContactCount: 2
    )

    package let maximumEncodedByteCount: Int
    package let maximumEventCount: Int
    package let maximumDirectTouchContactCount: Int
    package let maximumGestureContactCount: Int

    package init(
        maximumEncodedByteCount: Int,
        maximumEventCount: Int,
        maximumDirectTouchContactCount: Int,
        maximumGestureContactCount: Int
    ) {
        precondition(maximumEncodedByteCount > 0)
        precondition(maximumEventCount >= 0)
        precondition(maximumDirectTouchContactCount > 0)
        precondition(maximumGestureContactCount > 0)
        self.maximumEncodedByteCount = maximumEncodedByteCount
        self.maximumEventCount = maximumEventCount
        self.maximumDirectTouchContactCount = maximumDirectTouchContactCount
        self.maximumGestureContactCount = maximumGestureContactCount
    }

    package func maximumContactCount(for intent: GestureIntent) -> Int {
        intent == .directTouch
            ? maximumDirectTouchContactCount
            : maximumGestureContactCount
    }
}

public struct GestureRecording: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let name: String
    public let recordedAt: Date
    public let sourceScreen: RecordingScreen
    public let events: [RecordedTouchEvent]

    public init(
        name: String,
        recordedAt: Date,
        sourceScreen: RecordingScreen,
        events: [RecordedTouchEvent]
    ) {
        self.formatVersion = Self.currentFormatVersion
        self.name = name
        self.recordedAt = recordedAt
        self.sourceScreen = sourceScreen
        self.events = events
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        name = try container.decode(String.self, forKey: .name)
        recordedAt = try container.decode(Date.self, forKey: .recordedAt)
        sourceScreen = try container.decode(RecordingScreen.self, forKey: .sourceScreen)

        let limit = decoder.gestureRecordingLimits.maximumEventCount
        var eventContainer = try container.nestedUnkeyedContainer(forKey: .events)
        if let count = eventContainer.count, count > limit {
            throw GestureRecordingError.eventLimitExceeded(maximum: limit)
        }
        var decodedEvents: [RecordedTouchEvent] = []
        decodedEvents.reserveCapacity(min(eventContainer.count ?? 0, limit))
        while !eventContainer.isAtEnd {
            guard decodedEvents.count < limit else {
                throw GestureRecordingError.eventLimitExceeded(maximum: limit)
            }
            decodedEvents.append(try eventContainer.decode(RecordedTouchEvent.self))
        }
        events = decodedEvents
    }

    public var duration: TimeInterval { events.last?.time ?? 0 }

    public var maximumContactCount: Int {
        events.map(\.contacts.count).max() ?? 0
    }

    public func renamed(_ name: String) -> GestureRecording {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return GestureRecording(
            name: trimmed.isEmpty ? self.name : trimmed,
            recordedAt: recordedAt,
            sourceScreen: sourceScreen,
            events: events
        )
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case name
        case recordedAt
        case sourceScreen
        case events
    }
}

public struct RecordingScreen: Codable, Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(_ size: SimulatorPointSize) {
        self.init(width: Double(size.width), height: Double(size.height))
    }

    public var isValid: Bool {
        width.isFinite && height.isFinite && width > 0 && height > 0
    }
}

public enum RecordedTouchPhase: String, Codable, Equatable, Sendable {
    case begin
    case update
    case end
    case cancel
}

public struct RecordedTouchContact: Codable, Equatable, Sendable {
    public let id: Int
    public let x: Double
    public let y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public struct RecordedTouchEvent: Codable, Equatable, Sendable {
    public let time: TimeInterval
    public let gestureID: UUID
    public let phase: RecordedTouchPhase
    public let source: TouchSource
    public let intent: GestureIntent
    public let anchorX: Double
    public let anchorY: Double
    public let contacts: [RecordedTouchContact]

    public init(
        time: TimeInterval,
        gestureID: UUID,
        phase: RecordedTouchPhase,
        source: TouchSource,
        intent: GestureIntent,
        anchorX: Double,
        anchorY: Double,
        contacts: [RecordedTouchContact]
    ) {
        self.time = time
        self.gestureID = gestureID
        self.phase = phase
        self.source = source
        self.intent = intent
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.contacts = contacts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(TimeInterval.self, forKey: .time)
        gestureID = try container.decode(UUID.self, forKey: .gestureID)
        phase = try container.decode(RecordedTouchPhase.self, forKey: .phase)
        source = try container.decode(TouchSource.self, forKey: .source)
        intent = try container.decode(GestureIntent.self, forKey: .intent)
        anchorX = try container.decode(Double.self, forKey: .anchorX)
        anchorY = try container.decode(Double.self, forKey: .anchorY)

        let maximum = decoder.gestureRecordingLimits.maximumContactCount(for: intent)
        let eventIndex = decoder.recordedTouchEventIndex
        var contactContainer = try container.nestedUnkeyedContainer(forKey: .contacts)
        if let count = contactContainer.count, count > maximum {
            throw GestureRecordingError.contactLimitExceeded(
                event: eventIndex,
                maximum: maximum
            )
        }
        var decodedContacts: [RecordedTouchContact] = []
        decodedContacts.reserveCapacity(min(contactContainer.count ?? 0, maximum))
        while !contactContainer.isAtEnd {
            guard decodedContacts.count < maximum else {
                throw GestureRecordingError.contactLimitExceeded(
                    event: eventIndex,
                    maximum: maximum
                )
            }
            decodedContacts.append(try contactContainer.decode(RecordedTouchContact.self))
        }
        contacts = decodedContacts
    }

    private enum CodingKeys: String, CodingKey {
        case time
        case gestureID
        case phase
        case source
        case intent
        case anchorX
        case anchorY
        case contacts
    }
}

public enum GestureRecordingCodec {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        decoder(limits: .standard)
    }

    package static func decoder(limits: GestureRecordingLimits) -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.userInfo[.gestureRecordingLimits] = limits
        return decoder
    }

    public static func encode(_ recording: GestureRecording) throws -> Data {
        try encode(recording, limits: .standard)
    }

    public static func decode(_ data: Data) throws -> GestureRecording {
        try decode(data, limits: .standard)
    }

    package static func encode(
        _ recording: GestureRecording,
        limits: GestureRecordingLimits
    ) throws -> Data {
        try validate(recording, limits: limits)
        let data = try encoder().encode(recording)
        try validateEncodedByteCount(data.count, limits: limits)
        return data
    }

    package static func decode(
        _ data: Data,
        limits: GestureRecordingLimits
    ) throws -> GestureRecording {
        try validateEncodedByteCount(data.count, limits: limits)
        let recording = try decoder(limits: limits).decode(GestureRecording.self, from: data)
        try validate(recording, limits: limits)
        return recording
    }

    private static func validateEncodedByteCount(
        _ count: Int,
        limits: GestureRecordingLimits
    ) throws {
        guard count <= limits.maximumEncodedByteCount else {
            throw GestureRecordingError.encodedDataLimitExceeded(
                maximumBytes: limits.maximumEncodedByteCount
            )
        }
    }

    private static func validate(
        _ recording: GestureRecording,
        limits: GestureRecordingLimits
    ) throws {
        guard recording.formatVersion == GestureRecording.currentFormatVersion else {
            throw GestureRecordingError.unsupportedFormatVersion(recording.formatVersion)
        }
        guard recording.sourceScreen.isValid else {
            throw GestureRecordingError.invalidSourceScreen
        }
        guard recording.events.count <= limits.maximumEventCount else {
            throw GestureRecordingError.eventLimitExceeded(maximum: limits.maximumEventCount)
        }

        var previousTime: TimeInterval = 0
        for (index, event) in recording.events.enumerated() {
            let maximumContactCount = limits.maximumContactCount(for: event.intent)
            guard (1...maximumContactCount).contains(event.contacts.count) else {
                throw GestureRecordingError.contactLimitExceeded(
                    event: index,
                    maximum: maximumContactCount
                )
            }
            guard event.time.isFinite,
                  event.time >= previousTime,
                  event.anchorX.isNormalized,
                  event.anchorY.isNormalized,
                  event.contacts.allSatisfy({ $0.x.isNormalized && $0.y.isNormalized }),
                  Set(event.contacts.map(\.id)).count == event.contacts.count else {
                throw GestureRecordingError.invalidEvent(index)
            }
            previousTime = event.time
        }
    }
}

public enum GestureRecordingError: Error, Equatable, Sendable {
    case invalidSourceScreen
    case invalidEvent(Int)
    case encodedDataLimitExceeded(maximumBytes: Int)
    case eventLimitExceeded(maximum: Int)
    case contactLimitExceeded(event: Int, maximum: Int)
    case alreadyRecording
    case unsupportedFormatVersion(Int)
}

private extension Double {
    var isNormalized: Bool { isFinite && self >= 0 && self <= 1 }
}

private extension CodingUserInfoKey {
    static let gestureRecordingLimits = CodingUserInfoKey(
        rawValue: "com.glidex.gesture-recording-limits"
    )!
}

private extension Decoder {
    var gestureRecordingLimits: GestureRecordingLimits {
        userInfo[.gestureRecordingLimits] as? GestureRecordingLimits ?? .standard
    }

    var recordedTouchEventIndex: Int {
        codingPath.reversed().compactMap(\.intValue).first ?? 0
    }
}
