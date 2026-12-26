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
    static let defaultsEnabled = false

    static let apps: [HandsApp] = [
        HandsApp(name: "TextEdit", bundleID: "com.apple.TextEdit"),
        HandsApp(name: "Notes", bundleID: "com.apple.Notes")
    ]

    private static let blocked = [
        "send this email", "send the email", "send the message", "delete all", "rm -rf",
        "shutdown", "shut down", "sudo ", "format the disk"
    ]

    static func allowedApp(named raw: String) -> HandsApp? {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return apps.first { $0.name.lowercased() == needle || $0.bundleID.lowercased() == needle }
    }

    static func isHandsUtterance(_ utterance: String) -> Bool {
        plan(utterance: utterance) != nil || looksLikeOpenAndType(utterance.lowercased())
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
