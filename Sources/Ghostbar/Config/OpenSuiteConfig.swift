import Foundation

enum DictationMode: String {
    case pushToTalk
    case toggle
}

struct GhostbarVoiceSettings: Equatable {
    var dictationEnabled = false
    var dictationMode = DictationMode.toggle
    var voiceAICleanup = false
    var voiceActionEnabled = false
    var voiceScreenContext = true
    var stealthMode = true
    var notchHoverLineEnabled = true
    var taskListEnabled = true
    var handsModeEnabled = HandsAllowlist.defaultsEnabled
    var handsConfirmRisky = true
    var fnHoldMode = FnHoldMode.action
    var fnHoldTrigger = FnHoldTrigger.fnControl
    var voiceTalkBackEnabled = true
    var wakeWordEnabled = false
    var wakeWordPhrase = WakeWordMatcher.defaultPhrase

    static let defaults = GhostbarVoiceSettings()
}

// Optional shared OpenSuite settings. Missing or invalid files leave Ghostbar's own defaults untouched.
enum OpenSuiteConfig {
    static var defaultURL: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".config/opensuite/config.json")
    }

    static func load(from url: URL = defaultURL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              data.count <= 1_048_576,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json
    }

    static func bool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }

    static func string(_ value: Any?) -> String? {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolve(defaults: [String: Any], suite: [String: Any]?) -> GhostbarVoiceSettings {
        var settings = GhostbarVoiceSettings.defaults
        let ghostbar = suite?["ghostbar"] as? [String: Any]
        let shared = suite?["shared"] as? [String: Any]

        if let value = defaults["dictationEnabled"] as? Bool { settings.dictationEnabled = value }
        else if let value = bool(ghostbar?["dictationEnabled"]) { settings.dictationEnabled = value }

        if let raw = defaults["dictationMode"] as? String, let mode = DictationMode(rawValue: raw) {
            settings.dictationMode = mode
        } else if let raw = string(ghostbar?["dictationMode"]), let mode = DictationMode(rawValue: raw) {
            settings.dictationMode = mode
        }

        if let value = defaults["voiceAICleanup"] as? Bool { settings.voiceAICleanup = value }
        else if let value = bool(ghostbar?["voiceAICleanup"]) ?? bool(shared?["voiceCleanup"]) {
            settings.voiceAICleanup = value
        }

        if let value = defaults["voiceActionEnabled"] as? Bool { settings.voiceActionEnabled = value }
        else if let value = bool(ghostbar?["voiceActionEnabled"]) { settings.voiceActionEnabled = value }

        if let value = defaults["voiceScreenContext"] as? Bool { settings.voiceScreenContext = value }
        else if let value = bool(ghostbar?["voiceScreenContext"]) { settings.voiceScreenContext = value }

        if let value = defaults["opensuiteStealthMode"] as? Bool { settings.stealthMode = value }
        else if let value = bool(shared?["stealthMode"]) { settings.stealthMode = value }

        if let value = defaults["notchHoverLineEnabled"] as? Bool { settings.notchHoverLineEnabled = value }
        else if let value = bool(ghostbar?["notchHoverLineEnabled"]) { settings.notchHoverLineEnabled = value }

        if let value = defaults["taskListEnabled"] as? Bool { settings.taskListEnabled = value }
        else if let value = bool(ghostbar?["taskListEnabled"]) { settings.taskListEnabled = value }

        if let value = defaults["handsModeEnabled"] as? Bool { settings.handsModeEnabled = value }
        else if let value = bool(ghostbar?["handsModeEnabled"]) { settings.handsModeEnabled = value }

        if let value = defaults["handsConfirmRisky"] as? Bool { settings.handsConfirmRisky = value }
        else if let value = bool(ghostbar?["handsConfirmRisky"]) { settings.handsConfirmRisky = value }

        if let raw = defaults["fnHoldMode"] as? String, let mode = FnHoldMode(rawValue: raw) {
            settings.fnHoldMode = mode
        } else if let raw = string(ghostbar?["fnHoldMode"]), let mode = FnHoldMode(rawValue: raw) {
            settings.fnHoldMode = mode
        }

        if let raw = defaults["fnHoldTrigger"] as? String, let trigger = FnHoldTrigger(rawValue: raw) {
            settings.fnHoldTrigger = trigger
        } else if let raw = string(ghostbar?["fnHoldTrigger"]), let trigger = FnHoldTrigger(rawValue: raw) {
            settings.fnHoldTrigger = trigger
        } else if settings.fnHoldMode == .off {
            settings.fnHoldTrigger = .off
        }

        if let value = defaults["voiceTalkBackEnabled"] as? Bool { settings.voiceTalkBackEnabled = value }
        else if let value = bool(ghostbar?["voiceTalkBackEnabled"]) { settings.voiceTalkBackEnabled = value }

        if let value = defaults["wakeWordEnabled"] as? Bool { settings.wakeWordEnabled = value }
        else if let value = bool(ghostbar?["wakeWordEnabled"]) { settings.wakeWordEnabled = value }

        if let raw = defaults["wakeWordPhrase"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.wakeWordPhrase = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let raw = string(ghostbar?["wakeWordPhrase"]), !raw.isEmpty {
            settings.wakeWordPhrase = raw
        }

        return settings
    }

    static func snapshot(from defaults: UserDefaults, suiteURL: URL = defaultURL) -> GhostbarVoiceSettings {
        var stored: [String: Any] = [:]
        for key in ["dictationEnabled", "voiceAICleanup", "voiceActionEnabled", "voiceScreenContext",
                    "opensuiteStealthMode", "notchHoverLineEnabled", "taskListEnabled", "handsModeEnabled",
                    "handsConfirmRisky"] {
            if defaults.object(forKey: key) != nil { stored[key] = defaults.bool(forKey: key) }
        }
        if let mode = defaults.string(forKey: "dictationMode") { stored["dictationMode"] = mode }
        if let mode = defaults.string(forKey: "fnHoldMode") { stored["fnHoldMode"] = mode }
        if let trigger = defaults.string(forKey: "fnHoldTrigger") { stored["fnHoldTrigger"] = trigger }
        if defaults.object(forKey: "voiceTalkBackEnabled") != nil { stored["voiceTalkBackEnabled"] = defaults.bool(forKey: "voiceTalkBackEnabled") }
        if defaults.object(forKey: "wakeWordEnabled") != nil { stored["wakeWordEnabled"] = defaults.bool(forKey: "wakeWordEnabled") }
        if let phrase = defaults.string(forKey: "wakeWordPhrase") { stored["wakeWordPhrase"] = phrase }
        return resolve(defaults: stored, suite: load(from: suiteURL))
    }

    // Merge Ghostbar values into an existing ecosystem file, creating it only when the user saves voice settings.
    static func writeGhostbar(_ settings: GhostbarVoiceSettings, to url: URL = defaultURL) throws {
        var root = load(from: url) ?? [:]
        root["schemaVersion"] = root["schemaVersion"] ?? 1
        root["ecosystem"] = root["ecosystem"] ?? "opensuite"
        var apps = root["apps"] as? [String] ?? []
        for name in ["ghostbar", "openpad"] where !apps.contains(name) { apps.append(name) }
        root["apps"] = apps
        var shared = root["shared"] as? [String: Any] ?? [:]
        shared["stealthMode"] = settings.stealthMode
        shared["voiceCleanup"] = settings.voiceAICleanup
        root["shared"] = shared
        var ghostbar = root["ghostbar"] as? [String: Any] ?? [:]
        ghostbar["dictationEnabled"] = settings.dictationEnabled
        ghostbar["dictationMode"] = settings.dictationMode.rawValue
        ghostbar["voiceAICleanup"] = settings.voiceAICleanup
        ghostbar["voiceActionEnabled"] = settings.voiceActionEnabled
        ghostbar["voiceScreenContext"] = settings.voiceScreenContext
        ghostbar["notchHoverLineEnabled"] = settings.notchHoverLineEnabled
        ghostbar["taskListEnabled"] = settings.taskListEnabled
        ghostbar["handsModeEnabled"] = settings.handsModeEnabled
        ghostbar["handsConfirmRisky"] = settings.handsConfirmRisky
        ghostbar["fnHoldMode"] = settings.fnHoldMode.rawValue
        ghostbar["fnHoldTrigger"] = settings.fnHoldTrigger.rawValue
        ghostbar["voiceTalkBackEnabled"] = settings.voiceTalkBackEnabled
        ghostbar["wakeWordEnabled"] = settings.wakeWordEnabled
        ghostbar["wakeWordPhrase"] = settings.wakeWordPhrase
        root["ghostbar"] = ghostbar
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}
