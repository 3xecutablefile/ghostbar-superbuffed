import Foundation

enum FnHoldMode: String, Equatable {
    case off
    case action
    case dictation

    var voiceModeTitle: String {
        switch self {
        case .off: return "Off"
        case .action: return "Voice-to-Action"
        case .dictation: return "Dictation"
        }
    }
}

enum FnHoldEvent: Equatable {
    case start
    case stop
}

// Pure Hold-Fn state machine. The event tap feeds timestamps; tests drive the same transitions.
struct FnHoldMachine: Equatable {
    static let minimumDebounce: TimeInterval = 0.18
    static let maximumDebounce: TimeInterval = 0.22
    static let defaultDebounce: TimeInterval = 0.20

    let debounce: TimeInterval
    private(set) var fnDown = false
    private(set) var pending = false
    private(set) var cancelled = false
    private(set) var recording = false
    private(set) var pendingSince: TimeInterval?

    init(debounce: TimeInterval = FnHoldMachine.defaultDebounce) {
        self.debounce = min(Self.maximumDebounce, max(Self.minimumDebounce, debounce))
    }

    mutating func handleFnDown(at time: TimeInterval) -> FnHoldEvent? {
        guard !fnDown else { return nil }
        fnDown = true
        pending = true
        cancelled = false
        recording = false
        pendingSince = time
        return nil
    }

    mutating func handleFnUp(at time: TimeInterval) -> FnHoldEvent? {
        _ = time
        guard fnDown else { return nil }
        let wasRecording = recording
        reset()
        return wasRecording ? .stop : nil
    }

    mutating func handleOtherKey() -> FnHoldEvent? {
        guard fnDown, pending else { return nil }
        pending = false
        cancelled = true
        pendingSince = nil
        return nil
    }

    mutating func handleDebounceElapsed(at time: TimeInterval) -> FnHoldEvent? {
        guard fnDown, pending, !cancelled, let start = pendingSince else { return nil }
        guard time - start >= debounce else { return nil }
        return beginRecording()
    }

    mutating func handleDebounceTimer() -> FnHoldEvent? {
        guard fnDown, pending, !cancelled else { return nil }
        return beginRecording()
    }

    private mutating func beginRecording() -> FnHoldEvent {
        pending = false
        recording = true
        pendingSince = nil
        return .start
    }

    mutating func reset() {
        fnDown = false
        pending = false
        cancelled = false
        recording = false
        pendingSince = nil
    }
}
