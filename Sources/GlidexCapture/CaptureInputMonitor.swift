import AppKit

@MainActor
protocol CaptureInputMonitoring: AnyObject {
    func start(
        onOptionChange: @escaping @MainActor (Bool) -> Void,
        onDirectTouchShortcut: @escaping @MainActor () -> Void
    )

    func stop()
}

@MainActor
final class AppKitCaptureInputMonitor: CaptureInputMonitoring {
    private var globalModifierMonitor: Any?
    private var localModifierMonitor: Any?
    private var globalShortcutMonitor: Any?
    private var localShortcutMonitor: Any?

    func start(
        onOptionChange: @escaping @MainActor (Bool) -> Void,
        onDirectTouchShortcut: @escaping @MainActor () -> Void
    ) {
        if globalModifierMonitor == nil {
            globalModifierMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { _ in
                Task { @MainActor in
                    onOptionChange(
                        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
                    )
                }
            }
        }
        if localModifierMonitor == nil {
            localModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                onOptionChange(event.modifierFlags.contains(.option))
                return event
            }
        }
        if globalShortcutMonitor == nil {
            globalShortcutMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
                guard CaptureInputShortcut.isDirectTouchToggle(event) else { return }
                Task { @MainActor in onDirectTouchShortcut() }
            }
        }
        if localShortcutMonitor == nil {
            localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard CaptureInputShortcut.isDirectTouchToggle(event) else { return event }
                onDirectTouchShortcut()
                return nil
            }
        }
    }

    func stop() {
        if let globalModifierMonitor {
            NSEvent.removeMonitor(globalModifierMonitor)
            self.globalModifierMonitor = nil
        }
        if let localModifierMonitor {
            NSEvent.removeMonitor(localModifierMonitor)
            self.localModifierMonitor = nil
        }
        if let globalShortcutMonitor {
            NSEvent.removeMonitor(globalShortcutMonitor)
            self.globalShortcutMonitor = nil
        }
        if let localShortcutMonitor {
            NSEvent.removeMonitor(localShortcutMonitor)
            self.localShortcutMonitor = nil
        }
    }
}

enum CaptureInputShortcut {
    static func isDirectTouchToggle(_ event: NSEvent) -> Bool {
        isDirectTouchToggle(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags,
            isRepeat: event.isARepeat
        )
    }

    static func isDirectTouchToggle(
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        isRepeat: Bool = false
    ) -> Bool {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        return !isRepeat && charactersIgnoringModifiers?.lowercased() == "d" &&
            modifiers == [.control, .option]
    }
}
