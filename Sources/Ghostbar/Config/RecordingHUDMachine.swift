import Foundation

enum RecordingHUDPhase: Equatable {
    case idle
    case listening(level: Double)
    case transcribing
    case working

    var label: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening…"
        case .transcribing: return "Transcribing…"
        case .working: return "Working…"
        }
    }

    var isVisible: Bool { self != .idle }
}

struct RecordingHUDMachine: Equatable {
    private(set) var phase: RecordingHUDPhase = .idle

    mutating func startListening(level: Double = 0) {
        phase = .listening(level: Self.clamp(level))
    }

    mutating func updateLevel(_ level: Double) {
        guard case .listening = phase else { return }
        phase = .listening(level: Self.clamp(level))
    }

    mutating func beginTranscribing() {
        switch phase {
        case .listening, .transcribing:
            phase = .transcribing
        default:
            break
        }
    }

    mutating func beginWorking() {
        switch phase {
        case .listening, .transcribing, .working:
            phase = .working
        default:
            break
        }
    }

    mutating func finish() {
        phase = .idle
    }

    static func clamp(_ level: Double) -> Double {
        min(1, max(0, level))
    }
}
