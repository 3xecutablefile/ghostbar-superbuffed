import AppKit

class MovableWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var lastMouseDown: NSEvent?

    override func sendEvent(_ event: NSEvent) {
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

    func dragFromHeader() {
        guard let event = lastMouseDown,
              event.windowNumber == windowNumber,
              NSEvent.pressedMouseButtons & 1 != 0 else { return }
        lastMouseDown = nil
        // The page opts in only for blank header space; no synthetic events or JS coordinates.
        performDrag(with: event)
    }
}
