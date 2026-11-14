import Foundation
import GlidexCore

enum L10n {
    static func text(_ key: StaticString, _ arguments: CVarArg...) -> String {
        let format = NSLocalizedString(key.description, bundle: .main, comment: "")
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: Locale.current, arguments: arguments)
    }
}

enum StatusItemText {
    static func status(_ status: GlidexRuntimeStatus) -> String {
        switch status {
        case let .waiting(reason): L10n.text("Waiting — %@", waitingReason(reason))
        case .connecting: L10n.text("Connecting")
        case .active: L10n.text("Active")
        case .paused: L10n.text("Paused")
        case let .error(error): L10n.text("Error — %@", errorText(error))
        }
    }

    static func statusDescription(_ status: GlidexRuntimeStatus) -> String {
        L10n.text("Glidex: %@", self.status(status))
    }

    static func optionAnchor(_ status: StatusItemOptionAnchorStatus) -> String {
        switch status {
        case .unavailable: L10n.text("Unavailable")
        case .pointerOutsideSimulator: L10n.text("Pointer outside Simulator")
        case .activeAtPointer: L10n.text("Active at pointer")
        }
    }

    static func mode(_ mode: CaptureInputMode) -> String {
        switch mode {
        case .disabled: L10n.text("Disabled")
        case .navigate: L10n.text("Navigate")
        case .directTouch: L10n.text("Direct Touch")
        case .point: L10n.text("Point")
        case .edge: L10n.text("Edge")
        }
    }

    static func borderVisibility(_ visibility: BorderVisibility) -> String {
        switch visibility {
        case .hidden: L10n.text("Hidden")
        case .subtle: L10n.text("Subtle")
        case .normal: L10n.text("Normal")
        case .strong: L10n.text("Strong")
        }
    }

    private static func waitingReason(_ reason: String) -> String {
        switch reason {
        case "Looking for Simulator": L10n.text("Looking for Simulator")
        case "Reattaching to Simulator": L10n.text("Reattaching to Simulator")
        case "Looking for Simulator window": L10n.text("Looking for Simulator window")
        case "Pinned Simulator is unavailable": L10n.text("Pinned Simulator is unavailable")
        case "No booted Simulator": L10n.text("No booted Simulator")
        case "Simulator display changed during attachment":
            L10n.text("Simulator display changed during attachment")
        case "Locating Simulator screen": L10n.text("Locating Simulator screen")
        case "Simulator window closed": L10n.text("Simulator window closed")
        default: reason
        }
    }

    private static func errorText(_ error: GlidexRuntimeError) -> String {
        switch error {
        case .accessibilityPermission:
            L10n.text("Accessibility permission is required")
        case .simulatorNotRunning:
            L10n.text("Simulator is not running")
        case .ambiguousTarget:
            L10n.text("Multiple Simulator targets could not be matched")
        case let .unsupportedRuntime(version):
            L10n.text("%@ Simulators are not supported", version)
        case let .multitouchUnavailable(detail):
            L10n.text("MultitouchSupport unavailable: %@", detail)
        case let .hidInitialization(detail):
            L10n.text("HID backend failed: %@", detail)
        case let .other(detail):
            detail
        }
    }
}
