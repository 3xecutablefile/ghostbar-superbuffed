import Foundation

enum OrbHUDPhase: Equatable {
    case idle
    case listening(transcript: String, level: Double)
    case working(status: String)
    case speaking
    case done(message: String)

    var label: String {
        switch self {
        case .idle:
            return ""
        case .listening(let transcript, _):
            let preview = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            return preview.isEmpty ? "Listening…" : preview
        case .working(let status):
            let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Working…" : trimmed
        case .speaking:
            return "Speaking…"
        case .done(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Done." : trimmed
        }
    }

    var isVisible: Bool { self != .idle }

    var showsWaveform: Bool {
        if case .listening = self { return true }
        return false
    }

    var showsRings: Bool {
        if case .working = self { return true }
        return false
    }

    var showsSynapses: Bool { self == .speaking }

    var showsBreathing: Bool { self == .idle }
}

struct OrbHUDMachine: Equatable {
    private(set) var phase: OrbHUDPhase = .idle

    mutating func armIdle() {
        phase = .idle
    }

    mutating func startListening(level: Double = 0, transcript: String = "") {
        phase = .listening(transcript: transcript, level: Self.clamp(level))
    }

    mutating func updateLevel(_ level: Double) {
        guard case .listening(let transcript, _) = phase else { return }
        phase = .listening(transcript: transcript, level: Self.clamp(level))
    }

    mutating func updateTranscript(_ transcript: String) {
        guard case .listening(_, let level) = phase else { return }
        phase = .listening(transcript: transcript, level: level)
    }

    mutating func beginWorking(_ status: String) {
        switch phase {
        case .listening, .working, .speaking:
            phase = .working(status: status)
        case .idle, .done:
            break
        }
    }

    mutating func beginSpeaking() {
        switch phase {
        case .listening, .working, .speaking, .done:
            phase = .speaking
        case .idle:
            break
        }
    }

    mutating func finish(_ message: String) {
        switch phase {
        case .idle:
            break
        case .listening, .working, .speaking, .done:
            phase = .done(message: message)
        }
    }

    mutating func reset() {
        phase = .idle
    }

    static func clamp(_ level: Double) -> Double {
        min(1, max(0, level))
    }
}

struct SilenceEndpointer: Equatable {
    var silenceSeconds: TimeInterval = 1.3
    var speechThreshold: Double = 0.08
    var maxSeconds: TimeInterval = 12
    private(set) var heardSpeech = false
    private var startedAt: TimeInterval?
    private var lastVoiceAt: TimeInterval?

    mutating func reset() {
        heardSpeech = false
        startedAt = nil
        lastVoiceAt = nil
    }

    mutating func observe(level: Double, at now: TimeInterval) -> Bool {
        if startedAt == nil { startedAt = now }
        if let startedAt, now - startedAt >= maxSeconds { return true }
        if level >= speechThreshold {
            heardSpeech = true
            lastVoiceAt = now
            return false
        }
        guard heardSpeech, let lastVoiceAt else { return false }
        return now - lastVoiceAt >= silenceSeconds
    }
}
