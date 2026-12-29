import AVFoundation
import Foundation

@MainActor
final class VoiceTalkBack: NSObject, AVSpeechSynthesizerDelegate {
    var onStart: (() -> Void)?
    var onFinish: (() -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var speaking = false
    private var suppressFinish = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { speaking || synthesizer.isSpeaking }

    func speak(_ text: String) {
        let spoken = Self.prepare(text)
        stop()
        guard !spoken.isEmpty else {
            onFinish?()
            return
        }
        suppressFinish = false
        let utterance = AVSpeechUtterance(string: spoken)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.prefersAssistiveTechnologySettings = false
        if let voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
            ?? AVSpeechSynthesisVoice(language: "en-US") {
            utterance.voice = voice
        }
        speaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        suppressFinish = true
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speaking = true
            self.onStart?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speaking = false
            guard !self.suppressFinish else { return }
            self.onFinish?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speaking = false
            guard !self.suppressFinish else {
                self.suppressFinish = false
                return
            }
            self.onFinish?()
        }
    }

    static func prepare(_ text: String) -> String {
        var value = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count > 420 {
            let end = value.index(value.startIndex, offsetBy: 420)
            value = String(value[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "."
        }
        return value
    }
}
