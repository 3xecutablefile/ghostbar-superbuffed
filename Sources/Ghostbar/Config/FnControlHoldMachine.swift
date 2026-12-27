import Foundation

enum FnHoldTrigger: String, Equatable {
    case fnControl
    case fn
    case shortcuts
    case off

    var usesHoldMonitor: Bool { self == .fnControl || self == .fn }

    var settingsTitle: String {
        switch self {
        case .fnControl: return "Hold Fn + Control"
        case .fn: return "Hold Fn"
        case .shortcuts: return "Shortcuts only"
        case .off: return "Off"
        }
    }
}

// Pure Hold-Fn+Control state machine. Single Fn or single Control never starts recording.
struct FnControlHoldMachine: Equatable {
    static let defaultDebounce: TimeInterval = 0.15

    let debounce: TimeInterval
    private(set) var fnDown = false
    private(set) var controlDown = false
    private(set) var pending = false
    private(set) var cancelled = false
    private(set) var recording = false
    private(set) var pendingSince: TimeInterval?

    var chordDown: Bool { fnDown && controlDown }

    init(debounce: TimeInterval = FnControlHoldMachine.defaultDebounce) {
        self.debounce = max(0.12, min(0.18, debounce))
    }

    mutating func handleFlags(fnDown: Bool, controlDown: Bool, at time: TimeInterval) -> FnHoldEvent? {
        let wasChord = chordDown
        let wasRecording = recording
        self.fnDown = fnDown
        self.controlDown = controlDown
        if chordDown {
            if wasChord { return nil }
            pending = true
            cancelled = false
            recording = false
            pendingSince = time
            return nil
        }
        if wasRecording {
            resetChord()
            return .stop
        }
        if wasChord || pending {
            resetChord()
        }
        return nil
    }

    mutating func handleOtherKey() -> FnHoldEvent? {
        guard pending else { return nil }
        pending = false
        cancelled = true
        pendingSince = nil
        return nil
    }

    mutating func handleDebounceElapsed(at time: TimeInterval) -> FnHoldEvent? {
        guard chordDown, pending, !cancelled, let start = pendingSince else { return nil }
        guard time - start + 0.000_001 >= debounce else { return nil }
        return beginRecording()
    }

    mutating func handleDebounceTimer() -> FnHoldEvent? {
        guard chordDown, pending, !cancelled else { return nil }
        return beginRecording()
    }

    mutating func reset() {
        fnDown = false
        controlDown = false
        resetChord()
    }

    private mutating func beginRecording() -> FnHoldEvent {
        pending = false
        recording = true
        pendingSince = nil
        return .start
    }

    private mutating func resetChord() {
        pending = false
        cancelled = false
        recording = false
        pendingSince = nil
    }
}
