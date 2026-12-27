import Foundation

enum VoiceModelClient {
    static func complete(system: String, user: String, image: ChatAttachment? = nil) async throws -> String {
        let cfg = try BackendConfig.load()
        let model = UserDefaults.standard.string(forKey: cfg.selectedModelKey) ?? cfg.manualModel
        guard !model.isEmpty else { throw AttachmentError("Select a model in chat first.") }
        var attachments: [String] = []
        var store: [String: ChatAttachment] = [:]
        if let image {
            attachments = [image.id]
            store[image.id] = image
        }
        let messages = [
            AttachmentMessage(role: "system", content: system, attachments: []),
            AttachmentMessage(role: "user", content: user, attachments: attachments)
        ]
        var output = ""
        let append: (String) async -> Void = { token in output += token }
        if cfg.source == .openCode {
            try await OpenCodeService().stream(messages: messages, model: model, store: store, structured: true, onToken: append)
        } else {
            let (request, parser, _) = try WKWebViewWrapper.providerRequest(cfg, messages, model, store)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw AttachmentError("The provider rejected the voice request. Check the model and Settings.")
            }
            var decoder = StreamDecoder(isSSE: parser.isSSE)
            var line = Data()
            for try await byte in bytes {
                line.append(byte)
                guard byte == 10 else { continue }
                try Task.checkCancellation()
                for record in decoder.feed(line) {
                    if let token = parser.token(from: record) { output += token }
                }
                line.removeAll(keepingCapacity: true)
                if parser.isComplete { break }
            }
            if !parser.isComplete {
                for record in decoder.feed(line) + decoder.finish() {
                    if let token = parser.token(from: record) { output += token }
                }
            }
            if parser.errorMessage != nil { throw AttachmentError("The model could not complete the voice request.") }
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AttachmentError("The model returned no text.") }
        return trimmed
    }

    static func cleanup(_ transcript: String) async -> String {
        let local = DictationCleanup.local(transcript)
        do {
            let cleaned = try await complete(
                system: """
                Clean dictated speech into written text. Remove filler words, fix punctuation and grammar, \
                and preserve technical terms, names, paths, and identifiers exactly. Return only the cleaned text.
                """,
                user: local
            )
            return DictationCleanup.local(cleaned)
        } catch {
            return local
        }
    }
}
