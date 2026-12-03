import Foundation

protocol StreamParser {
    func token(from line: String) -> String?
    var isSSE: Bool { get }
    var sources: [[String: String]] { get }
    var errorMessage: String? { get }
    var isComplete: Bool { get }
}

extension StreamParser {
    var isSSE: Bool { true }
    var sources: [[String: String]] { [] }
    var errorMessage: String? { nil }
    var isComplete: Bool { false }
}

/// Preserve the provider's stream protocol while supplying actual retrieval sources.
struct SearchGroundedParser: StreamParser {
    let base: StreamParser
    let sources: [[String: String]]
    var isSSE: Bool { base.isSSE }
    var isComplete: Bool { base.isComplete }
    var errorMessage: String? { base.errorMessage }
    func token(from line: String) -> String? { base.token(from: line) }
}

// Keep bytes intact until a complete line arrives; UTF-8 can span network chunks.
struct StreamDecoder {
    let isSSE: Bool
    private var buffer = Data()
    private var eventLines: [String] = []

    init(isSSE: Bool) { self.isSSE = isSSE }

    mutating func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var records: [String] = []
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<end], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            buffer.removeSubrange(...end)
            records += consume(line)
        }
        return records
    }

    mutating func finish() -> [String] {
        var records = feed(Data([10]))
        records += consume("")
        return records
    }

    private mutating func consume(_ line: String) -> [String] {
        if !isSSE { return line.isEmpty ? [] : [line] }
        if line.isEmpty {
            let record = eventLines.joined(separator: "\n")
            eventLines.removeAll(keepingCapacity: true)
            return record.isEmpty ? [] : [record]
        }
        if line.hasPrefix("data:") {
            var value = String(line.dropFirst(5))
            if value.hasPrefix(" ") { value.removeFirst() }
            eventLines.append(value)
        }
        return []
    }
}

final class OllamaStreamParser: StreamParser {
    private(set) var errorMessage: String?
    private(set) var isComplete = false
    var isSSE: Bool { false }
    func token(from line: String) -> String? {
        guard let d = line.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else { return nil }
        if let error = j["error"] as? String { errorMessage = error; isComplete = true; return nil }
        if j["done"] as? Bool == true { isComplete = true }
        // /api/chat format
        if let msg = j["message"] as? [String: Any] { return msg["content"] as? String }
        // /api/generate fallback
        return j["response"] as? String
    }
}

final class AnthropicStreamParser: StreamParser {
    private(set) var errorMessage: String?
    private(set) var isComplete = false
    func token(from line: String) -> String? {
        var s = line
        if s.hasPrefix("data:") { s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty { return nil }
        guard let d = s.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        if j["type"] as? String == "error" {
            errorMessage = (j["error"] as? [String: Any])?["message"] as? String ?? "The model provider reported a streaming error."
            isComplete = true
            return nil
        }
        if j["type"] as? String == "message_stop" { isComplete = true; return nil }
        guard (j["type"] as? String) == "content_block_delta",
              let delta = j["delta"] as? [String: Any],
              (delta["type"] as? String) == "text_delta"
        else { return nil }
        return delta["text"] as? String
    }
}

final class OpenAIStreamParser: StreamParser {
    private(set) var errorMessage: String?
    private(set) var isComplete = false
    func token(from line: String) -> String? {
        var s = line
        if s.hasPrefix("data:") { s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
        if s == "[DONE]" { isComplete = true; return nil }
        if s.isEmpty { return nil }
        guard let d = s.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        if let error = j["error"], !(error is NSNull) {
            errorMessage = (error as? [String: Any])?["message"] as? String ?? (error as? String) ?? "The model provider reported a streaming error."
            isComplete = true
            return nil
        }
        guard let choices = j["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any]
        else { return nil }
        if let content = delta["content"] as? String, !content.isEmpty { return content }
        return delta["reasoning_content"] as? String
    }
}

final class ResponsesStreamParser: StreamParser {
    private(set) var sources: [[String: String]] = []
    private var seenURLs = Set<String>()
    private var completed = false
    private var receivedText = false
    private var failure: String?
    var isComplete: Bool { completed || failure != nil }
    var errorMessage: String? {
        failure ?? (completed ? nil : "Web search ended before the response completed. Please retry.")
    }

    private func addCitation(_ citation: [String: Any]) {
        guard citation["type"] as? String == "url_citation",
              let raw = citation["url"] as? String,
              let url = URL(string: raw), let host = url.host, !host.isEmpty,
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              seenURLs.insert(raw).inserted else { return }
        let title = (citation["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        sources.append(["url": raw, "title": title.isEmpty ? host : title])
    }

    func token(from line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = event["type"] as? String else { return nil }
        switch type {
        case "response.output_text.delta":
            let delta = event["delta"] as? String
            if let delta, !delta.isEmpty { receivedText = true }
            return delta
        case "response.refusal.delta":
            receivedText = true
            return event["delta"] as? String
        case "response.output_text.annotation.added":
            if let annotation = event["annotation"] as? [String: Any] { addCitation(annotation) }
        case "response.completed":
            guard !completed else { return nil }
            completed = true
            let response = event["response"] as? [String: Any] ?? [:]
            var text: [String] = []
            for item in response["output"] as? [[String: Any]] ?? [] {
                for content in item["content"] as? [[String: Any]] ?? [] {
                    for annotation in content["annotations"] as? [[String: Any]] ?? [] { addCitation(annotation) }
                    if content["type"] as? String == "output_text", let value = content["text"] as? String { text.append(value) }
                }
            }
            if !receivedText { return text.isEmpty ? nil : text.joined(separator: "\n\n") }
        case "response.failed", "response.incomplete", "error":
            let response = event["response"] as? [String: Any] ?? event
            let error = response["error"] as? [String: Any] ?? event
            let reason = (response["incomplete_details"] as? [String: Any])?["reason"] as? String
            failure = error["message"] as? String ?? reason ?? "Web search failed. Check the deployment's Responses/web_search support."
        default: break
        }
        return nil
    }
}
