import Foundation

struct OpenCodePromptIntent: Equatable {
    var task: String
    var folderName: String?
}

enum OpenCodePromptParser {
    private static let verbs = ["prompt", "ask", "tell"]
    private static let agents = ["opencode", "open code", "claude"]

    static func parse(_ utterance: String) -> OpenCodePromptIntent? {
        let trimmed = collapse(utterance.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        guard let agentRange = firstAgentRange(in: lowered) else { return nil }
        guard hasPromptVerb(lowered, before: agentRange.lowerBound) else { return nil }

        let originalAgent = originalSlice(trimmed, lowered: lowered, range: agentRange)
        guard !originalAgent.isEmpty else { return nil }

        let afterAgentLower = String(lowered[agentRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        let afterAgentOriginal = remainder(after: originalAgent, in: trimmed)

        if let folderFirst = parseFolderThenTask(afterLower: afterAgentLower, afterOriginal: afterAgentOriginal) {
            return folderFirst
        }
        if let taskFirst = parseTaskThenFolder(afterLower: afterAgentLower, afterOriginal: afterAgentOriginal) {
            return taskFirst
        }
        return nil
    }

    static func resolveFolder(_ name: String?,
                              home: String = NSHomeDirectory(),
                              isDirectory: (String) -> Bool = { path in
                                  var isDir: ObjCBool = false
                                  return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
                              }) -> String? {
        let homeURL = URL(fileURLWithPath: home, isDirectory: true)
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return isDirectory(homeURL.path) ? homeURL.path : nil
        }
        let expanded: String
        if raw.hasPrefix("~/") {
            expanded = homeURL.appendingPathComponent(String(raw.dropFirst(2))).path
        } else if raw == "~" {
            expanded = homeURL.path
        } else if raw.hasPrefix("/") {
            expanded = URL(fileURLWithPath: raw).standardizedFileURL.path
        } else {
            expanded = raw
        }

        var candidates: [String] = []
        if expanded.hasPrefix("/") {
            candidates.append(expanded)
        } else {
            let folder = expanded
            candidates.append(contentsOf: [
                homeURL.appendingPathComponent(folder).path,
                homeURL.appendingPathComponent("Desktop").appendingPathComponent(folder).path,
                homeURL.appendingPathComponent("Documents").appendingPathComponent(folder).path,
                homeURL.appendingPathComponent("Projects").appendingPathComponent(folder).path,
                homeURL.appendingPathComponent("Developer").appendingPathComponent(folder).path
            ])
        }
        return candidates.first(where: isDirectory)
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }

    static func terminalCommand(folder: String, executable: String) -> String {
        "cd -- \(shellQuote(folder)) && exec \(shellQuote(executable))"
    }

    static func terminalAppleScript(command: String) -> String {
        """
        tell application "Terminal"
            activate
            do script \(appleScriptQuote(command))
        end tell
        """
    }

    static func isSafePath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("\0") else { return false }
        let blocked = ["\n", "\r"]
        return !blocked.contains(where: { path.contains($0) })
    }

    private static func parseFolderThenTask(afterLower: String, afterOriginal: String) -> OpenCodePromptIntent? {
        guard afterLower.hasPrefix("in ") else { return nil }
        var restLower = String(afterLower.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        var restOriginal = dropPrefix("in ", from: afterOriginal)
        if restLower.hasPrefix("the ") {
            restLower = String(restLower.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            restOriginal = dropPrefix("the ", from: restOriginal)
        }
        if restLower.hasPrefix("folder ") {
            restLower = String(restLower.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            restOriginal = dropPrefix("folder ", from: restOriginal)
        }
        guard let toRange = restLower.range(of: " to ") else { return nil }
        let folderLower = String(restLower[..<toRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let taskLower = String(restLower[toRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folderLower.isEmpty, !taskLower.isEmpty else { return nil }
        let folder = originalPrefix(folderLower, in: restOriginal)
        let task = originalSuffix(after: " to ", in: restOriginal)
        guard !folder.isEmpty, !task.isEmpty else { return nil }
        return OpenCodePromptIntent(task: stripTask(task), folderName: folder)
    }

    private static func parseTaskThenFolder(afterLower: String, afterOriginal: String) -> OpenCodePromptIntent? {
        var restLower = afterLower
        var restOriginal = afterOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        if restLower.hasPrefix("to ") {
            restLower = String(restLower.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            restOriginal = dropPrefix("to ", from: restOriginal)
        } else if restLower.hasPrefix("that ") {
            restLower = String(restLower.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            restOriginal = dropPrefix("that ", from: restOriginal)
        } else {
            return nil
        }
        guard !restLower.isEmpty else { return nil }

        if let folder = trailingFolder(in: restLower) {
            let taskLower = String(restLower[..<folder.range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !taskLower.isEmpty else { return nil }
            let task = originalPrefix(taskLower, in: restOriginal)
            let folderName = originalSuffix(after: folder.marker, in: restOriginal)
            return OpenCodePromptIntent(task: stripTask(task), folderName: folderName.isEmpty ? folder.name : folderName)
        }
        return OpenCodePromptIntent(task: stripTask(restOriginal), folderName: nil)
    }

    private static func trailingFolder(in lowered: String) -> (name: String, marker: String, range: Range<String.Index>)? {
        let markers = [" in folder ", " in the folder ", " in "]
        for marker in markers {
            guard let range = lowered.range(of: marker, options: .backwards) else { continue }
            let name = String(lowered[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains(" to ") else { continue }
            if marker == " in " && (name.contains(" ") && name.split(separator: " ").count > 3) { continue }
            return (name, marker, range)
        }
        return nil
    }

    private static func firstAgentRange(in lowered: String) -> Range<String.Index>? {
        var found: Range<String.Index>?
        for agent in agents {
            guard let range = lowered.range(of: agent) else { continue }
            if found == nil || range.lowerBound < found!.lowerBound {
                found = range
            }
        }
        return found
    }

    private static func hasPromptVerb(_ lowered: String, before index: String.Index) -> Bool {
        let prefix = String(lowered[..<index])
        return verbs.contains { prefix.contains($0) } || prefix.contains("open code")
    }

    private static func originalSlice(_ original: String, lowered: String, range: Range<String.Index>) -> String {
        let start = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
        let end = lowered.distance(from: lowered.startIndex, to: range.upperBound)
        let originalLower = original.lowercased()
        guard start < originalLower.count, end <= originalLower.count else { return "" }
        let from = original.index(original.startIndex, offsetBy: start)
        let to = original.index(original.startIndex, offsetBy: end)
        return String(original[from..<to])
    }

    private static func remainder(after agent: String, in original: String) -> String {
        guard let range = original.range(of: agent, options: [.caseInsensitive]) else {
            return original
        }
        return String(original[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func dropPrefix(_ prefix: String, from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix(prefix) {
            return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func originalPrefix(_ loweredPrefix: String, in original: String) -> String {
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = min(trimmed.count, loweredPrefix.count)
        let end = trimmed.index(trimmed.startIndex, offsetBy: count)
        return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func originalSuffix(after marker: String, in original: String) -> String {
        if let range = original.range(of: marker, options: [.caseInsensitive]) {
            return String(original[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return original.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripTask(_ task: String) -> String {
        var value = task.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = value.last, ".!?".contains(last) {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
