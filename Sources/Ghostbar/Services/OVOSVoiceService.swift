import Foundation
import AVFoundation

struct OVOSGate {
    enum Event: Equatable { case wake, question(String), cancel }
    private let phrase: String
    private var armedAt: TimeInterval?
    private var lastWake: TimeInterval?

    private static func normalize(_ text: String) -> String {
        text.lowercased().split { $0.isWhitespace || $0 == "_" }.joined(separator: " ")
    }

    init?(phrase: String) {
        let key = Self.normalize(phrase)
        guard !key.isEmpty, key.count <= 128 else { return nil }
        self.phrase = key
    }

    mutating func disarm() { armedAt = nil }

    mutating func consume(_ bytes: Data, now: TimeInterval) -> Event? {
        guard bytes.count <= 65536,
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let type = object["type"] as? String,
              let data = object["data"] as? [String: Any] else { return nil }
        switch type {
        case "recognizer_loop:wakeword":
            guard let word = (data["utterance"] ?? data["wakeword"]) as? String,
                  Self.normalize(word) == phrase else { disarm(); return nil }
            if let lastWake, now - lastWake < 1 { return nil }
            armedAt = now
            lastWake = now
            return .wake
        case "recognizer_loop:utterance":
            guard let armedAt, now - armedAt < 15,
                  let alternatives = data["utterances"] as? [String],
                  let text = alternatives.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= 4096 else { return nil }
            disarm()
            return .question(text)
        case "mycroft.stop", "recognizer_loop:speech.recognition.unknown":
            disarm()
            return .cancel
        default: return nil
        }
    }
}

// The caller supplies growing answer snapshots. Never replay the spoken prefix.
struct VoiceSentences {
    private var consumed = 0
    private var finished = false

    mutating func take(_ answer: String, final: Bool) -> [String] {
        guard !finished, answer.count >= consumed else { return [] }
        var remainder = answer.dropFirst(consumed)
        var result: [String] = []
        var i = remainder.startIndex
        while i < remainder.endIndex {
            let next = remainder.index(after: i)
            let terminal = "!?。！？".contains(remainder[i]) ||
                (remainder[i] == "." && (next == remainder.endIndex || remainder[next].isWhitespace))
            if terminal || remainder[i].isNewline {
                let part = remainder[..<next]
                let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result.append(text) }
                consumed += part.count
                remainder = remainder[next...]
            }
            i = next
        }
        if final {
            finished = true
            let text = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { result.append(text) }
        }
        return result
    }
}

@MainActor
final class OVOSVoiceService {
    var onWake: (() -> Void)?
    var onQuestion: ((UUID, String) -> Void)?
    var onCancel: (() -> Void)?
    var onUnavailable: (() -> Void)?

    private let synth = AVSpeechSynthesizer()
    private var gate: OVOSGate?
    private var socket: URLSessionWebSocketTask?
    private var listener: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var request: UUID?
    private var sentences = VoiceSentences()

    @discardableResult
    func start(wakePhrase: String) -> Bool {
        stop()
        guard let configured = OVOSGate(phrase: wakePhrase) else { return false }
        gate = configured
        listener = Task { [weak self] in
            let session = URLSession(configuration: .ephemeral, delegate: LocalBusDelegate(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var delay = 1
            while !Task.isCancelled, self != nil {
                let ws = session.webSocketTask(with: URL(string: "ws://127.0.0.1:8181/core")!)
                ws.maximumMessageSize = 65536
                self?.socket = ws
                ws.resume()
                do {
                    while !Task.isCancelled {
                        let frame = try await ws.receive()
                        guard !Task.isCancelled, self?.socket === ws else { return }
                        delay = 1
                        switch frame {
                        case .string(let text): self?.receive(Data(text.utf8))
                        case .data(let data): self?.receive(data)
                        @unknown default: break
                        }
                    }
                } catch {
                    guard !Task.isCancelled, self?.socket === ws else { return }
                    ws.cancel()
                    self?.socket = nil
                    self?.gate?.disarm()
                    if self?.expiry != nil { self?.cancel() }
                    self?.onUnavailable?()
                    try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                    delay = min(delay * 2, 30)
                }
            }
        }
        return true
    }

    private func receive(_ data: Data) {
        guard let event = gate?.consume(data, now: ProcessInfo.processInfo.systemUptime) else { return }
        switch event {
        case .wake:
            clearTurn()
            expiry = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                self?.cancel()
            }
            onWake?()
        case .question(let text):
            expiry?.cancel()
            expiry = nil
            let id = UUID()
            request = id
            onQuestion?(id, text)
        case .cancel: cancel()
        }
    }

    func speak(_ answer: String, for id: UUID, final: Bool = false) {
        guard request == id else { return }
        for text in sentences.take(answer, final: final) {
            synth.speak(AVSpeechUtterance(string: text))
        }
    }

    private func clearTurn() {
        let active = request != nil || expiry != nil
        expiry?.cancel()
        expiry = nil
        request = nil
        sentences = VoiceSentences()
        synth.stopSpeaking(at: .immediate)
        if active { onCancel?() }
    }

    func cancel() {
        gate?.disarm()
        clearTurn()
    }

    func stop() {
        listener?.cancel()
        listener = nil
        socket?.cancel()
        socket = nil
        gate = nil
        clearTurn()
    }

    deinit {
        expiry?.cancel()
        listener?.cancel()
        socket?.cancel()
    }
}

private final class LocalBusDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
