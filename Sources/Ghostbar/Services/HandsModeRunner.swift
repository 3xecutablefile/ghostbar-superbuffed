import AppKit

enum HandsModeRunner {
    @MainActor
    static func confirm(_ plan: HandsPlan) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Run this local action?"
        alert.informativeText = "Ghostbar will open \(plan.appName) and type:\n\n\(plan.typedText)\n\nHands mode only allows TextEdit and Notes, and never sends mail or runs shell commands."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open and Type")
        alert.addButton(withTitle: "Cancel")
        alert.window.sharingType = .none
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func run(_ plan: HandsPlan) -> String {
        guard HandsAllowlist.allowedApp(named: plan.appName) != nil else {
            return "That app is not on the Hands allowlist."
        }
        guard AccessibilityBridge.isTrusted else {
            AccessibilityBridge.requestTrust()
            return "Allow Accessibility so Hands mode can type into \(plan.appName)."
        }
        let source = """
        tell application "\(plan.appName)"
            activate
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            return "Could not open \(plan.appName): \(error[NSAppleScript.errorMessage] ?? "AppleScript failed")."
        }
        if let url = applicationURL(for: plan) {
            NSWorkspace.shared.open(url)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        if plan.appName == "TextEdit" {
            var createError: NSDictionary?
            NSAppleScript(source: """
            tell application "TextEdit"
                if not (exists document 1) then make new document
                activate
            end tell
            """)?.executeAndReturnError(&createError)
        }
        let inserted = TextInjector.insert(plan.typedText)
        if inserted == .unavailable {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(plan.typedText, forType: .string)
            return "Opened \(plan.appName) and copied the draft. Allow Accessibility to type it automatically."
        }
        return "Opened \(plan.appName) and typed the draft."
    }

    private static func applicationURL(for plan: HandsPlan) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: plan.bundleID)
    }
}
