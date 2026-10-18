import AppKit

class MovableWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var lastMouseDown: NSEvent?

    override func sendEvent(_ event: NSEvent) {
        if handleDismissKey(event) { return }
        switch event.type {
        case .leftMouseDown:
            // Capture before WebKit handles the event and posts its asynchronous drag request.
            lastMouseDown = event
        case .leftMouseUp:
            lastMouseDown = nil
        default: break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleDismissKey(event) || super.performKeyEquivalent(with: event)
    }

    private func handleDismissKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, attachedSheet == nil else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let escape = event.keyCode == 53 && modifiers.isEmpty
        let close = modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "w"
        guard escape || close else { return false }
        performClose(nil)
        return true
    }

    func dragFromHeader() {
        guard let event = lastMouseDown,
              event.windowNumber == windowNumber,
              NSEvent.pressedMouseButtons & 1 != 0 else { return }
        lastMouseDown = nil
        // The page opts in only for blank header space; no synthetic events or JS coordinates.
        performDrag(with: event)
    }
}
