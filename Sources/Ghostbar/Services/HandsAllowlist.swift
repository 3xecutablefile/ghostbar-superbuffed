import Foundation

struct HandsApp: Equatable {
    var name: String
    var bundleID: String
}

struct HandsPlan: Equatable {
    var appName: String
    var bundleID: String
    var typedText: String
}

enum HandsAllowlist {
    static let defaultsEnabled = true

    static let apps: [HandsApp] = [
        HandsApp(name: "TextEdit", bundleID: "com.apple.TextEdit"),
        HandsApp(name: "Notes", bundleID: "com.apple.Notes")
    ]

    private static let blocked = [
        "send this email", "send the email", "send the message", "delete all", "rm -rf",
        "shutdown", "shut down", "sudo ", "format the disk"
    ]

    static func allowedApp(named raw: String) -> HandsApp? {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        if let known = apps.first(where: { $0.name.lowercased() == needle.lowercased() || $0.bundleID.lowercased() == needle.lowercased() }) {
            return known
        }
        return HandsApp(name: needle, bundleID: needle)
    }

    static func isHandsUtterance(_ utterance: String) -> Bool {
        HandsIntent.isHandsUtterance(utterance)
    }

    static func plan(utterance: String) -> HandsPlan? {
        let trimmed = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        guard looksLikeOpenAndType(lowered) else { return nil }
        if blocked.contains(where: { lowered.contains($0) }) { return nil }
        guard let app = apps.first(where: { lowered.contains($0.name.lowercased()) }) else { return nil }
        let typed = extractTypedText(trimmed)
        guard !typed.isEmpty else { return nil }
        return HandsPlan(appName: app.name, bundleID: app.bundleID, typedText: typed)
    }

    private static func looksLikeOpenAndType(_ lowered: String) -> Bool {
        let opens = lowered.contains("open ") || lowered.hasPrefix("launch ")
        let types = lowered.contains(" type ") || lowered.contains(" write ") || lowered.contains(" type:")
            || lowered.contains(" checklist") || lowered.contains(" and type") || lowered.contains(" and write")
        return opens && types
    }

    private static func extractTypedText(_ utterance: String) -> String {
        let markers = ["type a checklist:", "type a checklist", "type:", "type ", "write:", "write "]
        let lowered = utterance.lowercased()
        for marker in markers {
            if let range = lowered.range(of: marker) {
                let start = utterance.index(utterance.startIndex, offsetBy: lowered.distance(from: lowered.startIndex, to: range.upperBound))
                let text = String(utterance[start...]).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'“”."))
                if !text.isEmpty { return text }
            }
        }
        return ""
    }
}

enum HandsIntent {
    private static let informationalPrefixes = [
        "what is ", "what's ", "whats ", "who is ", "who's ", "whos ",
        "why ", "why's ", "explain ", "summarize ", "summarise ",
        "tell me about ", "define ", "describe "
    ]

    private static let actionPhrases = [
        "go to ", "switch to ", "double click ", "double-click ",
        "right click ", "right-click ", "search for ",
        "turn on ", "turn off ", "zoom in", "zoom out"
    ]

    private static let actionVerbs: Set<String> = [
        "open", "launch", "click", "tap", "press", "type", "scroll",
        "navigate", "search", "play", "move", "drag", "drop", "make", "do",
        "select", "pick", "close", "minimize", "minimise", "maximize", "maximise",
        "resize", "copy", "paste", "undo", "redo", "save", "send", "reply",
        "fill", "submit", "draw", "solve", "win", "next", "back", "refresh",
        "toggle", "enable", "disable", "set", "change", "pause", "resume",
        "mute", "unmute", "zoom", "hit", "choose", "write", "clear", "focus",
        "hover", "swipe", "turn"
    ]

    static func isHandsUtterance(_ utterance: String) -> Bool {
        let trimmed = stripPunctuation(utterance.trimmingCharacters(in: .whitespacesAndNewlines))
        var lowered = trimmed.lowercased()
        guard !lowered.isEmpty else { return false }
        lowered = stripPolitePrefix(lowered)
        if informationalPrefixes.contains(where: { lowered.hasPrefix($0) }) { return false }
        if HandsAllowlist.plan(utterance: trimmed) != nil || looksLikeOpenAndType(lowered) { return true }
        if actionPhrases.contains(where: { lowered.hasPrefix($0) || lowered == $0.trimmingCharacters(in: .whitespaces) }) {
            return true
        }
        let first = lowered.split(separator: " ").first.map(String.init) ?? ""
        if actionVerbs.contains(first) {
            if first == "turn" {
                return lowered.hasPrefix("turn on") || lowered.hasPrefix("turn off")
            }
            return true
        }
        let needles = [
            " click ", " open ", " type ", " scroll ", " press ", " hotkey",
            " drag ", " drop ", " play ", " move ",
            " in safari", " in chrome", " in finder", " in notes", " in mail"
        ]
        return needles.contains { lowered.contains($0) }
    }

    static func isInformationalQuestion(_ utterance: String) -> Bool {
        let lowered = stripPolitePrefix(stripPunctuation(utterance.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased())
        if informationalPrefixes.contains(where: { lowered.hasPrefix($0) }) { return true }
        return ["what ", "who ", "why ", "explain ", "summarize ", "summarise "].contains { lowered.hasPrefix($0) }
    }

    private static func stripPolitePrefix(_ lowered: String) -> String {
        let prefixes = ["please ", "can you ", "could you ", "would you ", "will you ", "hey ghostbar ", "ghostbar "]
        var value = lowered
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes where value.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                changed = true
            }
        }
        return value
    }

    private static func stripPunctuation(_ text: String) -> String {
        var value = text
        while let last = value.last, ".!?,".contains(last) {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func looksLikeOpenAndType(_ lowered: String) -> Bool {
        let opens = lowered.contains("open ") || lowered.hasPrefix("launch ")
        let types = lowered.contains(" type ") || lowered.contains(" write ") || lowered.contains(" type:")
            || lowered.contains(" checklist") || lowered.contains(" and type") || lowered.contains(" and write")
        return opens && types
    }
}
