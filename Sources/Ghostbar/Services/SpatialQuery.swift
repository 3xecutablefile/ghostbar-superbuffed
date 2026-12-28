import Foundation

enum SpatialQuery {
    static func isSpatial(_ utterance: String) -> Bool {
        let lowered = normalizedUtterance(utterance)
        guard !lowered.isEmpty else { return false }
        if lowered.hasPrefix("point to ") || lowered.hasPrefix("point at ") { return true }
        if lowered.hasPrefix("highlight ") || lowered.hasPrefix("highlight the ") { return true }
        if lowered.contains("on screen") && (lowered.hasPrefix("find ") || lowered.hasPrefix("locate ")
            || lowered.hasPrefix("where") || lowered.hasPrefix("show ")) { return true }
        if lowered.hasPrefix("show me ") {
            if conversationalShowMe(lowered) { return false }
            return target(from: utterance) != nil && (looksLikeUITarget(lowered) || shortTarget(utterance))
        }
        if lowered.hasPrefix("where's ") || lowered.hasPrefix("where is ") || lowered.hasPrefix("where are ")
            || lowered.contains(" where is ") || lowered.contains(" where's ") {
            return target(from: utterance) != nil && looksLikeUITarget(lowered)
        }
        if lowered.hasPrefix("locate ") || lowered.hasPrefix("find the ") || lowered.hasPrefix("find ") {
            return looksLikeUITarget(lowered) || target(from: utterance) != nil
        }
        if lowered.hasPrefix("how do i find ") || lowered.hasPrefix("how can i find ")
            || lowered.hasPrefix("where can i find ") || lowered.hasPrefix("where do i find ")
            || lowered.hasPrefix("how do i get to ") {
            return target(from: utterance) != nil
        }
        if lowered.contains("show me where") || lowered.hasPrefix("show me where ") {
            return target(from: utterance) != nil
        }
        return false
    }

    static func target(from utterance: String) -> String? {
        var text = stripTrailingPunctuation(utterance.trimmingCharacters(in: .whitespacesAndNewlines))
        let lowered = text.lowercased()
        let prefixes = [
            "can you show me the ", "can you show me ", "please show me the ", "please show me ",
            "show me the ", "show me ",
            "highlight the ", "highlight ",
            "point to the ", "point to ", "point at the ", "point at ",
            "where's the ", "where's ", "where is the ", "where is ", "where are the ", "where are ",
            "locate the ", "locate ", "find the ", "find ",
            "how do i find the ", "how do i find ", "how can i find the ", "how can i find ",
            "where can i find the ", "where can i find ", "where do i find the ", "where do i find ",
            "how do i get to the ", "how do i get to ",
            "show me where the ", "show me where "
        ]
        if let range = firstPrefixRange(in: lowered, prefixes: prefixes) {
            text = String(text[range.upperBound...])
        } else {
            for prefix in prefixes where lowered.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        for suffix in [" on screen", " on the screen", " on my screen"] {
            if text.lowercased().hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count))
            }
        }
        let cleaned = stripTrailingPunctuation(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return cleaned.isEmpty ? nil : cleaned
    }

    static func matchScore(query: String, candidate: String) -> Double {
        let q = normalize(query)
        let c = normalize(candidate)
        guard !q.isEmpty, !c.isEmpty else { return 0 }
        if q == c { return 1 }
        if c.contains(q) || q.contains(c) { return 0.86 }
        let qTokens = Set(q.split(separator: " ").map(String.init))
        let cTokens = Set(c.split(separator: " ").map(String.init))
        let overlap = qTokens.intersection(cTokens).count
        guard overlap > 0 else { return 0 }
        return Double(overlap) / Double(max(qTokens.count, 1))
    }

    private static func looksLikeUITarget(_ lowered: String) -> Bool {
        let conversational = ["lunch", "dinner", "go for", "travel", "live", "from here", "should i"]
        if conversational.contains(where: { lowered.contains($0) }) { return false }
        let uiHints = ["button", "unmute", "mute", "export", "save", "menu", "icon", "tab",
                       "checkbox", "toggle", "field", "search", "close", "share", "record",
                       "grok", "bot", "settings", "submit", "bar"]
        if uiHints.contains(where: { lowered.contains($0) }) { return true }
        // Short "where's X" questions about a named control.
        if let target = target(from: lowered), target.split(separator: " ").count <= 4 { return true }
        return false
    }

    private static func shortTarget(_ utterance: String) -> Bool {
        guard let target = target(from: utterance) else { return false }
        return target.split(separator: " ").count <= 6
    }

    private static func conversationalShowMe(_ lowered: String) -> Bool {
        ["show me how", "show me why", "show me what", "show me an example"].contains { lowered.hasPrefix($0) }
    }

    private static func normalizedUtterance(_ utterance: String) -> String {
        stripTrailingPunctuation(utterance.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
    }

    private static func stripTrailingPunctuation(_ text: String) -> String {
        var value = text
        while let last = value.last, ".!?,".contains(last) {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func firstPrefixRange(in lowered: String, prefixes: [String]) -> Range<String.Index>? {
        for prefix in prefixes {
            if let range = lowered.range(of: prefix) { return range }
        }
        return nil
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
