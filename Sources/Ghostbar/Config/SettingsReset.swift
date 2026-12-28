import Foundation

protocol SettingsResetStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: SettingsResetStore {}

enum SettingsReset {
    static let shortcutPrefixes = ["shortcut", "captureShortcut", "toggleShortcut", "dictationShortcut", "voiceActionShortcut"]

    static let resettableKeys: [String] = {
        var keys = [
            "dictationEnabled", "dictationMode", "voiceAICleanup", "voiceActionEnabled",
            "voiceScreenContext", "opensuiteStealthMode", "notchHoverLineEnabled",
            "taskListEnabled", "handsModeEnabled", "handsConfirmRisky", "fnHoldMode",
            "fnHoldTrigger", "voiceTalkBackEnabled", "wakeWordEnabled", "wakeWordPhrase",
            "uiTextScale", "uiAppearance", "uiSendWithCommand",
            "alwaysOnTop", "systemPrompt", "screenshotPrompt"
        ]
        for prefix in shortcutPrefixes {
            keys.append("\(prefix)Modifiers")
            keys.append("\(prefix)Key")
        }
        return keys
    }()

    static let preservedKeys = [
        "backendType", "backendURL", "backendAPIKey", "backendSource", "customManualModel",
        "selectedModel", "openCodeSelectedModel", "openCodeModelOverride"
    ]

    static func apply(to store: SettingsResetStore, suiteURL: URL = OpenSuiteConfig.defaultURL) {
        for key in resettableKeys {
            store.removeObject(forKey: key)
        }
        let defaults = GhostbarVoiceSettings.defaults
        store.set(defaults.dictationEnabled, forKey: "dictationEnabled")
        store.set(defaults.dictationMode.rawValue, forKey: "dictationMode")
        store.set(defaults.voiceAICleanup, forKey: "voiceAICleanup")
        store.set(defaults.voiceActionEnabled, forKey: "voiceActionEnabled")
        store.set(defaults.voiceScreenContext, forKey: "voiceScreenContext")
        store.set(defaults.notchHoverLineEnabled, forKey: "notchHoverLineEnabled")
        store.set(defaults.taskListEnabled, forKey: "taskListEnabled")
        store.set(defaults.handsModeEnabled, forKey: "handsModeEnabled")
        store.set(defaults.handsConfirmRisky, forKey: "handsConfirmRisky")
        store.set(defaults.fnHoldMode.rawValue, forKey: "fnHoldMode")
        store.set(defaults.fnHoldTrigger.rawValue, forKey: "fnHoldTrigger")
        store.set(defaults.voiceTalkBackEnabled, forKey: "voiceTalkBackEnabled")
        store.set(defaults.wakeWordEnabled, forKey: "wakeWordEnabled")
        store.set(defaults.wakeWordPhrase, forKey: "wakeWordPhrase")
        store.set(true, forKey: "alwaysOnTop")
        store.set(1.0, forKey: "uiTextScale")
        store.set("system", forKey: "uiAppearance")
        store.set(false, forKey: "uiSendWithCommand")
        try? OpenSuiteConfig.writeGhostbar(defaults, to: suiteURL)
    }
}
