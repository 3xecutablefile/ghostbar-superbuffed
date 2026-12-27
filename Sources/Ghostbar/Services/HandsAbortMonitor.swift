import AppKit

@MainActor
final class HandsAbortMonitor {
    var onAbort: (() -> Void)?
    private var localKeys: Any?
    private var globalKeys: Any?
    private var localMouse: Any?
    private var globalMouse: Any?
    private var origin = PointD(x: 0, y: 0)
    private var armed = false
    private var ignoreUntil = Date.distantPast

    func start() {
        stop()
        let mouse = NSEvent.mouseLocation
        origin = PointD(x: Double(mouse.x), y: Double(mouse.y))
        armed = true
        localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event)
            return event
        }
        globalKeys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event)
        }
        let mouseMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        localMouse = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { [weak self] event in
            self?.handleMouse()
            return event
        }
        globalMouse = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] _ in
            self?.handleMouse()
        }
    }

    func noteSynthesizedCursor() {
        let mouse = NSEvent.mouseLocation
        origin = PointD(x: Double(mouse.x), y: Double(mouse.y))
        ignoreUntil = Date().addingTimeInterval(HandsCursorMotion.abortGrace)
    }

    func stop() {
        armed = false
        for monitor in [localKeys, globalKeys, localMouse, globalMouse] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        localKeys = nil
        globalKeys = nil
        localMouse = nil
        globalMouse = nil
    }

    private func handleKey(_ event: NSEvent) {
        guard armed else { return }
        if event.keyCode == 53 {
            abort()
        }
    }

    private func handleMouse() {
        guard armed else { return }
        if HandsExecutor.synthesizing { return }
        if Date() < ignoreUntil { return }
        let mouse = NSEvent.mouseLocation
        let current = PointD(x: Double(mouse.x), y: Double(mouse.y))
        if HandsAbort.mouseMoved(from: origin, to: current) {
            abort()
        }
    }

    private func abort() {
        guard armed else { return }
        armed = false
        onAbort?()
    }
}
