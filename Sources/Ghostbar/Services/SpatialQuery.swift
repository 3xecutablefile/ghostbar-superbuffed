import Foundation

enum SpatialQuery {
    static func isSpatial(_ utterance: String) -> Bool {
        let lowered = utterance.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowered.isEmpty else { return false }
        if lowered.hasPrefix("point to ") || lowered.hasPrefix("point at ") { return true }
        if lowered.contains("on screen") && (lowered.hasPrefix("find ") || lowered.hasPrefix("locate ")
            || lowered.hasPrefix("where")) { return true }
        if lowered.hasPrefix("where's ") || lowered.hasPrefix("where is ") || lowered.hasPrefix("where are ") {
            return target(from: utterance) != nil && looksLikeUITarget(lowered)
        }
        if lowered.hasPrefix("locate ") || lowered.hasPrefix("find the ") { return looksLikeUITarget(lowered) }
        return false
    }

    static func target(from utterance: String) -> String? {
        var text = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("?") { text.removeLast() }
        let lowered = text.lowercased()
        let prefixes = [
            "point to the ", "point to ", "point at the ", "point at ",
            "where's the ", "where's ", "where is the ", "where is ", "where are the ", "where are ",
            "locate the ", "locate ", "find the ", "find "
        ]
        for prefix in prefixes where lowered.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        for suffix in [" on screen", " on the screen", " on my screen"] {
            if text.lowercased().hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count))
            }
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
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
                       "checkbox", "toggle", "field", "search", "close", "share", "record"]
        if uiHints.contains(where: { lowered.contains($0) }) { return true }
        // Short "where's X" questions about a named control.
        if let target = target(from: lowered), target.split(separator: " ").count <= 4 { return true }
        return false
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
