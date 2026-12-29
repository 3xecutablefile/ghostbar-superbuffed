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
        checkFnHoldMachine()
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
        require(fromSuite.fnHoldMode == .action, "Hold Fn defaults to Voice-to-Action")
        require(fromSuite.fnHoldTrigger == .fnControl, "Push-to-talk defaults to Hold Fn + Control")

        let suiteFn: [String: Any] = ["ghostbar": ["fnHoldMode": "dictation"]]
        require(OpenSuiteConfig.resolve(defaults: [:], suite: suiteFn).fnHoldMode == .dictation,
                "OpenSuite can select Hold-Fn dictation")
        require(OpenSuiteConfig.resolve(defaults: ["fnHoldMode": "off"], suite: suiteFn).fnHoldMode == .off,
                "Saved Ghostbar fnHoldMode wins over OpenSuite")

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
        require((written["ghostbar"] as? [String: Any])?["fnHoldMode"] as? String == "action", "Hold-Fn mode is written to OpenSuite")
        require((written["ghostbar"] as? [String: Any])?["fnHoldTrigger"] as? String == "fnControl",
                "Hold Fn + Control is written to OpenSuite")
        require(OpenSuiteConfig.bool((written["ghostbar"] as? [String: Any])?["voiceTalkBackEnabled"]) == true,
                "Talk-back is written to OpenSuite")
        require((written["ghostbar"] as? [String: Any])?["wakeWordEnabled"] == nil,
                "Wake-word settings are not written to OpenSuite")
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
        require(VoiceActionRouter.plan(utterance: "where is the button to open the grok bot bot", selectedText: "", appName: "Finder").kind == .point,
                "Where-is Grok Bot questions take the visual highlight path")
        require(VoiceActionRouter.plan(utterance: "show me the Grok Bot button", selectedText: "", appName: "Finder").kind == .point,
                "Show-me UI questions take the visual highlight path")
        require(VoiceActionRouter.plan(utterance: "Add 'finish the video' to my list", selectedText: "", appName: "Notes").kind == .taskAdd,
                "Voice can add a notch task")
        require(VoiceActionRouter.plan(utterance: "open TextEdit and type a checklist: milk", selectedText: "", appName: "Finder").kind == .hands,
                "Hands utterances are classified separately from answers")
        require(VoiceActionRouter.plan(utterance: "open Safari and search for weather", selectedText: "", appName: "Finder").kind == .hands,
                "Hands can target apps beyond TextEdit and Notes")
        require(VoiceActionRouter.plan(utterance: "play the best chess move", selectedText: "", appName: "Chess").kind == .hands,
                "Play commands route to Hands")
        require(VoiceActionRouter.plan(utterance: "move the knight to f3", selectedText: "", appName: "Chess").kind == .hands,
                "Move commands route to Hands")
        require(VoiceActionRouter.plan(utterance: "drag this piece to e4", selectedText: "", appName: "Chess").kind == .hands,
                "Drag commands route to Hands")
        require(VoiceActionRouter.plan(utterance: "what is the capital of France", selectedText: "", appName: "Safari").kind == .answer,
                "Informational questions stay answers")
        require(VoiceActionRouter.plan(utterance: "where is the button", selectedText: "", appName: "Finder").kind == .point,
                "Where-is button questions stay highlights")
        require(VoiceActionRouter.plan(utterance: "prompt opencode to fix tests", selectedText: "", appName: "Finder").kind == .openCode,
                "OpenCode prompts take the first-class voice action")
        require(GhostbarVoiceSettings.defaults.voiceTalkBackEnabled, "Voice talk-back is on by default")
        require(GhostbarVoiceSettings.defaults.fnHoldTrigger == .fnControl, "Fn + Control remains the Ultron trigger")
        require(VoiceActionRouter.plan(utterance: "how do I find the settings button", selectedText: "", appName: "Finder").kind == .point,
                "How-do-I-find UI questions take the Nūs highlight path")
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

    static func checkFnHoldMachine() {
        require(GhostbarVoiceSettings.defaults.fnHoldMode == .action, "Hold Fn is enabled by default")
        require(FnHoldMachine.defaultDebounce >= 0.18 && FnHoldMachine.defaultDebounce <= 0.22,
                "Hold-Fn debounce stays in the 180–220ms window")

        var tap = FnHoldMachine()
        require(tap.handleFnDown(at: 1.00) == nil, "Fn down starts the hold timer")
        require(tap.pending && !tap.recording, "A quick Fn tap stays pending")
        require(tap.handleFnUp(at: 1.05) == nil, "Release before debounce does not start recording")
        require(!tap.recording && !tap.fnDown, "Early release returns to idle")

        var hold = FnHoldMachine()
        require(hold.handleFnDown(at: 2.00) == nil, "Fn down arms debounce")
        require(hold.handleDebounceElapsed(at: 2.10) == nil, "Debounce does not fire early")
        require(hold.handleDebounceElapsed(at: 2.20) == .start, "Holding past debounce starts recording")
        require(hold.recording, "Recording stays active while Fn is held")
        require(hold.handleFnUp(at: 2.80) == .stop, "Release after debounce stops recording")
        require(!hold.recording && !hold.fnDown, "Stop returns to idle")

        var combo = FnHoldMachine()
        require(combo.handleFnDown(at: 3.00) == nil, "Fn down arms a combo-cancellable hold")
        require(combo.handleOtherKey() == nil, "Another key cancels the pending hold")
        require(combo.cancelled && !combo.pending, "Fn+key leaves the hold cancelled")
        require(combo.handleDebounceElapsed(at: 3.30) == nil, "Cancelled holds never start recording")
        require(combo.handleFnUp(at: 3.40) == nil, "Release after Fn+key does not stop a recording that never started")

        var lateCombo = FnHoldMachine()
        _ = lateCombo.handleFnDown(at: 4.00)
        require(lateCombo.handleDebounceElapsed(at: 4.20) == .start, "A clean hold still starts")
        require(lateCombo.handleOtherKey() == nil, "Keys pressed after recording starts do not emit stop")
        require(lateCombo.recording, "Recording continues until Fn is released")
        require(lateCombo.handleFnUp(at: 4.50) == .stop, "Fn release still stops after a later key")

        var timer = FnHoldMachine()
        _ = timer.handleFnDown(at: 5.00)
        require(timer.handleDebounceTimer() == .start, "The hold timer starts recording when Fn is still down")
        require(timer.handleFnUp(at: 5.40) == .stop, "Timer-started recording stops on Fn release")
    }
}
