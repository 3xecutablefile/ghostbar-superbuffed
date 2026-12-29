import Foundation

enum VoiceActionKind: String {
    case rewrite
    case draftReply
    case answer
    case copy
    case openChat
    case insert
    case refuse
    case point
    case taskAdd
    case taskShow
    case hands
    case openCode
}

struct VoiceActionPlan: Equatable {
    var kind: VoiceActionKind
    var instruction: String
}

enum VoiceActionRouter {
    private static let unsafe = [
        "delete all", "delete everything", "rm -rf", "format the disk", "erase the disk",
        "shutdown", "shut down", "restart the mac", "send this email", "send the email",
        "send the message now", "run this command", "execute this", "sudo ", "drop table",
        "wipe the", "factory reset"
    ]

    static func plan(utterance: String, selectedText: String, appName: String,
                     handsModeEnabled: Bool = true, fnHoldActionMode: Bool = true) -> VoiceActionPlan {
        let instruction = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = instruction.lowercased()
        guard !instruction.isEmpty else { return VoiceActionPlan(kind: .answer, instruction: instruction) }
        if unsafe.contains(where: { lowered.contains($0) }) {
            return VoiceActionPlan(kind: .refuse, instruction: instruction)
        }
        if OpenCodePromptParser.parse(instruction) != nil {
            return VoiceActionPlan(kind: .openCode, instruction: instruction)
        }
        if SpatialQuery.isSpatial(instruction) {
            return VoiceActionPlan(kind: .point, instruction: instruction)
        }
        if let command = TaskCommand.parse(instruction) {
            switch command {
            case .add: return VoiceActionPlan(kind: .taskAdd, instruction: instruction)
            case .show: return VoiceActionPlan(kind: .taskShow, instruction: instruction)
            }
        }
        if matches(lowered, ["copy that", "copy this", "copy the selection", "copy selected"]) {
            return VoiceActionPlan(kind: .copy, instruction: instruction)
        }
        if matches(lowered, ["open chat", "open ghostbar", "ask in chat"]) {
            return VoiceActionPlan(kind: .openChat, instruction: instruction)
        }
        if matches(lowered, ["draft a reply", "write a reply", "draft reply"])
            || ((lowered == "reply" || lowered.hasPrefix("reply ") || lowered.hasPrefix("respond "))
                && !selectedText.isEmpty) {
            return VoiceActionPlan(kind: .draftReply, instruction: instruction)
        }
        if matches(lowered, ["rewrite", "revise", "edit this", "make this", "shorten", "make it",
                             "fix grammar", "translate", "bullet", "more formal", "friendlier"]) {
            return VoiceActionPlan(kind: selectedText.isEmpty ? .answer : .rewrite, instruction: instruction)
        }
        if isQuestion(lowered) || HandsIntent.isInformationalQuestion(instruction) {
            return VoiceActionPlan(kind: .answer, instruction: instruction)
        }
        if handsModeEnabled && fnHoldActionMode && HandsIntent.isHandsUtterance(instruction) {
            return VoiceActionPlan(kind: .hands, instruction: instruction)
        }
        if !handsModeEnabled && HandsIntent.isHandsUtterance(instruction) {
            return VoiceActionPlan(kind: .hands, instruction: instruction)
        }
        if !selectedText.isEmpty {
            return VoiceActionPlan(kind: .rewrite, instruction: instruction)
        }
        if looksLikeDictation(lowered) {
            return VoiceActionPlan(kind: .insert, instruction: instruction)
        }
        _ = appName
        return VoiceActionPlan(kind: .answer, instruction: instruction)
    }

    static func isQuestion(_ lowered: String) -> Bool {
        if lowered.hasSuffix("?") { return true }
        return ["what ", "why ", "how ", "who ", "when ", "where ", "which ", "explain ", "summarize ",
                "summarise ", "tell me ", "can you explain"].contains { lowered.hasPrefix($0) }
    }

    private static func looksLikeDictation(_ lowered: String) -> Bool {
        lowered.split(separator: " ").count >= 6 && !isQuestion(lowered)
    }

    private static func matches(_ lowered: String, _ needles: [String]) -> Bool {
        needles.contains { lowered.contains($0) }
    }
}

enum TextInjectionStrategy: String {
    case accessibility
    case paste
    case unavailable
}

enum TextInjection {
    static func strategy(accessibilityTrusted: Bool, axSucceeded: Bool) -> TextInjectionStrategy {
        if axSucceeded { return .accessibility }
        if accessibilityTrusted { return .paste }
        return .unavailable
    }
}
