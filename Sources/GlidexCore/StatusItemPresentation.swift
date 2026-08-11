import Foundation

public enum StatusItemOptionAnchorStatus: Equatable, Sendable {
    case unavailable
    case pointerOutsideSimulator
    case activeAtPointer
}

public struct StatusItemPresentation: Equatable, Sendable {
    public let symbolName: String
    public let optionAnchorStatus: StatusItemOptionAnchorStatus?
    public var usesTemplateImage: Bool { true }

    public init(snapshot: GlidexAppSnapshot) {
        self.symbolName = Self.symbolName(for: snapshot.status)
        self.optionAnchorStatus = Self.optionAnchorStatus(for: snapshot)
    }

    private static func symbolName(for status: GlidexRuntimeStatus) -> String {
        switch status {
        case .active: "hand.draw.fill"
        case .waiting: "hourglass"
        case .connecting: "arrow.triangle.2.circlepath"
        case .paused: "pause.circle"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private static func optionAnchorStatus(
        for snapshot: GlidexAppSnapshot
    ) -> StatusItemOptionAnchorStatus? {
        guard snapshot.preferences.inputMode == .navigate,
              snapshot.optionAnchorAvailability != .inactive else { return nil }
        guard snapshot.status == .active, snapshot.preferences.isEnabled else {
            return .unavailable
        }
        switch snapshot.optionAnchorAvailability {
        case .inactive: return nil
        case .outsideSimulator: return .pointerOutsideSimulator
        case .available: return .activeAtPointer
        }
    }
}
