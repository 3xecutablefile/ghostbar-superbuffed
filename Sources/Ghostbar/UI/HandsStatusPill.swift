import AppKit

@MainActor
final class HandsStatusPill {
    var onStop: (() -> Void)?
    private var panel: NSPanel?
    private var label: NSTextField?
    private var stopButton: NSButton?

    func show(status: String) {
        ensurePanel()
        label?.stringValue = status
        place()
        panel?.orderFrontRegardless()
    }

    func update(_ status: String) {
        label?.stringValue = status
        place()
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        label = nil
        stopButton = nil
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = HandsPillPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 32),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.level = ChatWindow.pinnedLevel
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 32))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        content.layer?.cornerRadius = 16

        let text = NSTextField(labelWithString: "Hands")
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .white
        text.lineBreakMode = .byTruncatingTail
        text.frame = NSRect(x: 12, y: 7, width: 196, height: 18)

        let stop = NSButton(title: "Stop", target: nil, action: nil)
        stop.bezelStyle = .inline
        stop.font = .systemFont(ofSize: 11, weight: .semibold)
        stop.frame = NSRect(x: 214, y: 4, width: 56, height: 24)
        stop.contentTintColor = .white
        let handler = StopHandler()
        handler.onStop = { [weak self] in self?.onStop?() }
        stop.target = handler
        stop.action = #selector(StopHandler.pressed)
        objc_setAssociatedObject(window, "handsStopHandler", handler, .OBJC_ASSOCIATION_RETAIN)

        content.addSubview(text)
        content.addSubview(stop)
        window.contentView = content
        panel = window
        label = text
        stopButton = stop
    }

    private func place() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let width = max(240, min(420, CGFloat((label?.stringValue.count ?? 12) * 7 + 90)))
        let height: CGFloat = 32
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 0)
        let x = screen.frame.midX - width / 2
        let y = top - height - 22
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
        panel.contentView?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        label?.frame = NSRect(x: 12, y: 7, width: width - 84, height: 18)
        stopButton?.frame = NSRect(x: width - 66, y: 4, width: 56, height: 24)
        panel.contentView?.layer?.cornerRadius = height / 2
    }
}

private final class HandsPillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class StopHandler: NSObject {
    var onStop: (() -> Void)?
    @objc func pressed() { onStop?() }
}
