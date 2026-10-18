// Swift / macOS 13+: keep modal Settings above the pinned chat panel.
import AppKit

final class SettingsPanel: NSPanel {
    override var level: NSWindow.Level {
        get { super.level }
        // runModal(for:) assigns the ordinary modal level (8), below pinned chat.
        set { super.level = NSWindow.Level(rawValue: max(newValue.rawValue, ChatWindow.settingsLevel.rawValue)) }
    }

    override func close() {
        if NSApp.modalWindow === self { NSApp.stopModal(withCode: .cancel) }
        super.close()
    }
}
