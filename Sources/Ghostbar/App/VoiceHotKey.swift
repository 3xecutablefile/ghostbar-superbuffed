import AppKit

// Global dictation / voice-to-action triggers. Events are observed, never swallowed, so typing stays in the focused app.
final class VoiceHotKey: @unchecked Sendable {
    enum Mode { case dictation, action }

    var onPress: ((Mode) -> Void)?
    var onRelease: ((Mode) -> Void)?
    var isSuspended = false

    private var dictation = RecordingShortcut.dictation
    private var action = RecordingShortcut.voiceAction
    private var dictationMode = DictationMode.toggle
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var flagsMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var held = Set<Mode>()
    private var toggled = Set<Mode>()

    func reload() {
        dictation = .dictation
        action = .voiceAction
        dictationMode = OpenSuiteConfig.snapshot(from: .standard).dictationMode
    }

    func start() {
        stop()
        reload()
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
        }
    }

    func stop() {
        for monitor in [localMonitor, globalMonitor, flagsMonitor, globalFlagsMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        localMonitor = nil
        globalMonitor = nil
        flagsMonitor = nil
        globalFlagsMonitor = nil
        held.removeAll()
        toggled.removeAll()
    }

    private func handle(_ event: NSEvent) {
        guard !isSuspended, !event.isARepeat else { return }
        if matches(event, shortcut: dictation) {
            handleMatch(.dictation, down: event.type == .keyDown, pushToTalk: dictationMode == .pushToTalk)
        }
        if matches(event, shortcut: action) {
            handleMatch(.action, down: event.type == .keyDown, pushToTalk: true)
        }
    }

    private func handleFlags(_ event: NSEvent) {
        guard !isSuspended else { return }
        if dictation.key.isEmpty {
            let down = modifiersMatch(event.modifierFlags, shortcut: dictation)
            handleMatch(.dictation, down: down, pushToTalk: dictationMode == .pushToTalk, fromFlags: true)
        }
        if action.key.isEmpty {
            let down = modifiersMatch(event.modifierFlags, shortcut: action)
            handleMatch(.action, down: down, pushToTalk: true, fromFlags: true)
        }
    }

    private func handleMatch(_ mode: Mode, down: Bool, pushToTalk: Bool, fromFlags: Bool = false) {
        if pushToTalk {
            if down {
                guard !held.contains(mode) else { return }
                held.insert(mode)
                DispatchQueue.main.async { [weak self] in self?.onPress?(mode) }
            } else if held.contains(mode) {
                held.remove(mode)
                DispatchQueue.main.async { [weak self] in self?.onRelease?(mode) }
            }
            return
        }
        guard down, !fromFlags || dictation.key.isEmpty else { return }
        if toggled.contains(mode) {
            toggled.remove(mode)
            DispatchQueue.main.async { [weak self] in self?.onRelease?(mode) }
        } else {
            toggled.insert(mode)
            DispatchQueue.main.async { [weak self] in self?.onPress?(mode) }
        }
    }

    private func matches(_ event: NSEvent, shortcut: RecordingShortcut) -> Bool {
        guard !shortcut.key.isEmpty else { return false }
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        return chars == shortcut.key.lowercased() && modifiersMatch(event.modifierFlags, shortcut: shortcut)
    }

    private func modifiersMatch(_ flags: NSEvent.ModifierFlags, shortcut: RecordingShortcut) -> Bool {
        let current = flags.intersection([.command, .option, .control, .shift])
        return current == shortcut.modifiers.intersection([.command, .option, .control, .shift])
    }
}
