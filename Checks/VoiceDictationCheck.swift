import AppKit
import Foundation

@main
struct VoiceDictationCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func main() throws {
        try checkOpenSuiteFallback()
        try checkOpenSuiteMerge()
        checkCleanup()
        checkRouter()
        checkInjection()
        checkShortcuts()
        print("Voice dictation checks passed")
    }

    static func checkOpenSuiteFallback() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("opensuite-missing-\(UUID().uuidString).json")
        require(OpenSuiteConfig.load(from: missing) == nil, "Missing OpenSuite file must fall back")
        let resolved = OpenSuiteConfig.resolve(defaults: [:], suite: nil)
        require(resolved == .defaults, "Current users keep Ghostbar defaults when OpenSuite is absent")
        require(!resolved.dictationEnabled && !resolved.voiceActionEnabled, "Voice modes stay off by default")

        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("opensuite-broken-\(UUID().uuidString).json")
        try Data("{not json".utf8).write(to: broken)
        require(OpenSuiteConfig.load(from: broken) == nil, "Invalid OpenSuite JSON must fall back")
        try? FileManager.default.removeItem(at: broken)

        let suite: [String: Any] = [
            "ghostbar": ["dictationEnabled": true, "dictationMode": "pushToTalk"],
            "shared": ["voiceCleanup": true, "stealthMode": true]
        ]
        let fromSuite = OpenSuiteConfig.resolve(defaults: [:], suite: suite)
        require(fromSuite.dictationEnabled && fromSuite.dictationMode == .pushToTalk, "OpenSuite fills unset Ghostbar keys")
        require(fromSuite.voiceAICleanup, "Shared voiceCleanup applies when Ghostbar has no local value")

        let localWins = OpenSuiteConfig.resolve(defaults: ["dictationEnabled": false, "voiceAICleanup": false], suite: suite)
        require(!localWins.dictationEnabled && !localWins.voiceAICleanup, "Saved Ghostbar settings win over OpenSuite")
    }

    static func checkOpenSuiteMerge() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("opensuite-\(UUID().uuidString)", isDirectory: true)
        let url = dir.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original: [String: Any] = [
            "schemaVersion": 1,
            "ecosystem": "opensuite",
            "apps": ["openpad"],
            "openpad": ["trigger": "rightOption"],
            "shared": ["theme": "system"]
        ]
        try JSONSerialization.data(withJSONObject: original).write(to: url)
        var settings = GhostbarVoiceSettings.defaults
        settings.dictationEnabled = true
        settings.voiceActionEnabled = true
        settings.voiceAICleanup = true
        try OpenSuiteConfig.writeGhostbar(settings, to: url)
        let written = OpenSuiteConfig.load(from: url)!
        require((written["openpad"] as? [String: Any])?["trigger"] as? String == "rightOption", "Unrelated OpenPad keys survive Ghostbar writes")
        require((written["shared"] as? [String: Any])?["theme"] as? String == "system", "Unrelated shared keys survive")
        require((written["apps"] as? [String])?.contains("ghostbar") == true, "Ghostbar is listed in the ecosystem")
        require(OpenSuiteConfig.bool((written["ghostbar"] as? [String: Any])?["dictationEnabled"]) == true, "Ghostbar voice settings are written")
        try? FileManager.default.removeItem(at: dir)
    }

    static func checkCleanup() {
        let cleaned = DictationCleanup.local("um can you take a look at the onboarding bug uh on the mobile app")
        require(!cleaned.lowercased().contains(" um"), "Filler um is removed")
        require(!cleaned.lowercased().split(separator: " ").contains("uh"), "Filler uh is removed")
        require(cleaned.hasPrefix("Can"), "Sentence start is capitalized")
        require(cleaned.hasSuffix("."), "Spoken sentences gain terminal punctuation")

        let technical = DictationCleanup.local("please check Ghostbar Superbuffed and the ggml-small.en model in ~/.ollama-chat")
        require(technical.contains("Ghostbar"), "Product names are preserved")
        require(technical.contains("ggml-small.en"), "Model filenames are preserved: \(technical)")
        require(technical.contains("~/.ollama-chat"), "Paths are preserved: \(technical)")
        require(DictationCleanup.local("hello. next sentence").contains("Next"),
                "A period followed by a space still starts a new sentence")
        require(DictationCleanup.looksTechnical("OpenCode"), "CamelCase tokens are technical")
        require(DictationCleanup.looksTechnical("API"), "Acronyms are technical")
        require(DictationCleanup.local("I like this approach").contains("like"), "The verb like is kept")
        require(DictationCleanup.local("").isEmpty, "Empty transcripts stay empty")
    }

    static func checkRouter() {
        require(VoiceActionRouter.plan(utterance: "make this shorter", selectedText: "Hello there friends", appName: "Mail").kind == .rewrite,
                "Selected text plus an edit command rewrites in place")
        require(VoiceActionRouter.plan(utterance: "make this shorter", selectedText: "", appName: "Mail").kind == .answer,
                "Edit commands without a selection answer in the overlay")
        require(VoiceActionRouter.plan(utterance: "draft a reply to this", selectedText: "Can we meet?", appName: "Mail").kind == .draftReply,
                "Reply commands draft a response")
        require(VoiceActionRouter.plan(utterance: "what does this error mean?", selectedText: "", appName: "Xcode").kind == .answer,
                "Questions stay in the overlay")
        require(VoiceActionRouter.plan(utterance: "copy this", selectedText: "abc", appName: "Notes").kind == .copy,
                "Copy is a safe local action")
        require(VoiceActionRouter.plan(utterance: "please delete all files on the disk", selectedText: "", appName: "Finder").kind == .refuse,
                "Destructive commands are refused")
        require(VoiceActionRouter.plan(utterance: "send this email now", selectedText: "Hi", appName: "Mail").kind == .refuse,
                "Outbound send actions are refused")
        require(VoiceActionRouter.isQuestion("how should I reply to this?"), "Question detection")
        require(VoiceActionRouter.plan(utterance: "Where's unmute?", selectedText: "", appName: "zoom.us").kind == .point,
                "Spatial UI questions draw a pointer")
        require(VoiceActionRouter.plan(utterance: "Add 'finish the video' to my list", selectedText: "", appName: "Notes").kind == .taskAdd,
                "Voice can add a notch task")
        require(VoiceActionRouter.plan(utterance: "open TextEdit and type a checklist: milk", selectedText: "", appName: "Finder").kind == .hands,
                "Hands utterances are classified separately from answers")
    }

    static func checkInjection() {
        require(TextInjection.strategy(accessibilityTrusted: true, axSucceeded: true) == .accessibility, "AX insert wins")
        require(TextInjection.strategy(accessibilityTrusted: true, axSucceeded: false) == .paste, "Paste is the fallback")
        require(TextInjection.strategy(accessibilityTrusted: false, axSucceeded: false) == .unavailable, "No inject without Accessibility")
    }

    static func checkShortcuts() {
        require(RecordingShortcut.defaultDictation.displayString == "⌃⌥⌘D", "Default dictation shortcut")
        require(RecordingShortcut.defaultVoiceAction.displayString == "⌃⌥⌘V", "Default voice-to-action shortcut")
        require(RecordingShortcut.defaultDictation.key == "d", "Dictation uses a key so it does not steal modifier holds")
        require(RecordingShortcut.toggle.displayString == "⌃⌥⌘G", "Existing show/hide shortcut is unchanged")
        require(RecordingShortcut.default.modifiers == [.command, .option], "Existing chat microphone chord is unchanged")
    }
}
