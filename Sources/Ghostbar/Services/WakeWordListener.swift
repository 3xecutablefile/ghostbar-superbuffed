import AVFoundation
import Foundation
import Speech

@MainActor
final class WakeWordListener {
    var onWake: ((String) -> Void)?
    var onPartial: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var phrase = WakeWordMatcher.defaultPhrase
    private var running = false
    private var lastWake = Date.distantPast
    private var restartWork: DispatchWorkItem?

    var isRunning: Bool { running }

    static var speechAuthorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    static var microphoneAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestSpeechAccess(_ completion: @escaping (Bool) -> Void) {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            completion(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async { completion(status == .authorized) }
            }
        default:
            completion(false)
        }
    }

    func start(phrase: String) {
        self.phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? WakeWordMatcher.defaultPhrase
            : phrase
        guard Self.microphoneAuthorized, Self.speechAuthorized else {
            stop()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            stop()
            return
        }
        stopEngineOnly()
        running = true
        startEngine()
    }

    func stop() {
        running = false
        restartWork?.cancel()
        restartWork = nil
        stopEngineOnly()
    }

    private func startEngine() {
        guard running else { return }
        guard let recognizer, recognizer.isAvailable else { return }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handle(result: result, error: error)
            }
        }

        do {
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
        } catch {
            input.removeTap(onBus: 0)
            request.endAudio()
            task?.cancel()
            scheduleRestart()
        }
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        guard running else { return }
        if let result {
            let text = result.bestTranscription.formattedString
            onPartial?(text)
            if WakeWordMatcher.containsWakeWord(text, configuredPhrase: phrase) {
                let now = Date()
                guard now.timeIntervalSince(lastWake) > 1.4 else { return }
                lastWake = now
                let command = WakeWordMatcher.commandAfterWakeWord(text, configuredPhrase: phrase) ?? ""
                stopEngineOnly()
                onWake?(command)
                return
            }
            if result.isFinal {
                scheduleRestart()
            }
        } else if error != nil {
            scheduleRestart()
        }
    }

    private func scheduleRestart() {
        guard running else { return }
        stopEngineOnly()
        let work = DispatchWorkItem { [weak self] in
            self?.startEngine()
        }
        restartWork?.cancel()
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func stopEngineOnly() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }
}
