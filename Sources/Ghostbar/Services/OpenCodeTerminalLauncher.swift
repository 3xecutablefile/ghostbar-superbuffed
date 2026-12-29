import AppKit
import Foundation

enum OpenCodeTerminalLauncher {
    struct LaunchResult: Equatable {
        var ok: Bool
        var message: String
    }

    @MainActor
    static func prompt(_ intent: OpenCodePromptIntent) async -> LaunchResult {
        guard let folder = OpenCodePromptParser.resolveFolder(intent.folderName),
              OpenCodePromptParser.isSafePath(folder) else {
            return LaunchResult(ok: false, message: "I could not find that folder.")
        }
        guard let executable = OpenCodeInstallation.executable()?.path,
              OpenCodePromptParser.isSafePath(executable) else {
            return LaunchResult(ok: false, message: "OpenCode is not installed.")
        }
        let command = OpenCodePromptParser.terminalCommand(folder: folder, executable: executable)
        let script = OpenCodePromptParser.terminalAppleScript(command: command)
        guard runAppleScript(script) else {
            return LaunchResult(ok: false, message: "Could not open Terminal for OpenCode.")
        }
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        pastePrompt(intent.task)
        return LaunchResult(ok: true, message: "Prompted OpenCode.")
    }

    @discardableResult
    private static func runAppleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return false }
        script.executeAndReturnError(&error)
        return error == nil
    }

    @MainActor
    private static func pastePrompt(_ prompt: String) {
        let pasteboard = NSPasteboard.general
        let previous = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(prompt, forType: .string)
        sendKeystroke(keyCode: 9, flags: .maskCommand) // V
        sendKeystroke(keyCode: 36, flags: []) // Return
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            pasteboard.clearContents()
            if let previous {
                pasteboard.setString(previous, forType: .string)
            }
        }
    }

    private static func sendKeystroke(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
