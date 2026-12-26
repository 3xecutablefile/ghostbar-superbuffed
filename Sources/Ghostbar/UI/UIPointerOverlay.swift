import AppKit

@MainActor
final class UIPointerOverlay {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?

    func point(at appKitPoint: PointD, label: String, stealth: Bool) {
        dismiss()
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(NSPoint(x: appKitPoint.x, y: appKitPoint.y)) })
                ?? NSScreen.main ?? screens.first else { return }
        let union = screens.reduce(screen.frame) { $0.union($1.frame) }
        let window = PointerPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.level = ChatWindow.pinnedLevel
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.sharingType = stealth ? .none : .readOnly
        window.ignoresMouseEvents = false
        let view = PointerCanvas(frame: NSRect(origin: .zero, size: union.size))
        view.target = NSPoint(x: appKitPoint.x - union.minX, y: appKitPoint.y - union.minY)
        view.label = label
        view.onDismiss = { [weak self] in self?.dismiss() }
        window.contentView = view
        window.onCancel = { [weak self] in self?.dismiss() }
        panel = window
        window.orderFrontRegardless()
        view.startPulse()
        installKeys()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.fadeOut() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2, execute: work)
    }

    func dismiss() {
        hideWork?.cancel()
        hideWork = nil
        removeKeys()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func fadeOut() {
        guard let panel else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduce {
            dismiss()
            return
        }
        panel.animator().alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            Task { @MainActor in self?.dismiss() }
        }
    }

    private func installKeys() {
        removeKeys()
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { Task { @MainActor in self?.dismiss() } }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in self?.dismiss() }
                return nil
            }
            return event
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        keyMonitor = nil
        localKeyMonitor = nil
    }
}

private final class PointerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class PointerCanvas: NSView {
    var target = NSPoint.zero
    var label = ""
    var onDismiss: (() -> Void)?
    private var pulse: CGFloat = 0
    private var timer: Timer?

    override var isFlipped: Bool { false }

    func startPulse() {
        timer?.invalidate()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.pulse += 0.12
                self.needsDisplay = true
            }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tip = target
        let tail = NSPoint(x: tip.x + 54, y: tip.y - 72)
        let pulseSize = 10 + 4 * abs(sin(pulse))
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSBezierPath(ovalIn: NSRect(x: tip.x - pulseSize, y: tip.y - pulseSize,
                                    width: pulseSize * 2, height: pulseSize * 2)).fill()

        let arrow = NSBezierPath()
        arrow.move(to: tip)
        arrow.line(to: NSPoint(x: tip.x + 18, y: tip.y - 8))
        arrow.line(to: NSPoint(x: tip.x + 12, y: tip.y - 10))
        arrow.line(to: tail)
        arrow.line(to: NSPoint(x: tip.x + 16, y: tip.y - 18))
        arrow.line(to: NSPoint(x: tip.x + 8, y: tip.y - 16))
        arrow.close()
        NSColor.white.setFill()
        arrow.fill()
        NSColor.black.withAlphaComponent(0.35).setStroke()
        arrow.lineWidth = 1
        arrow.stroke()

        if !label.isEmpty {
            let text = label as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let size = text.size(withAttributes: attrs)
            let box = NSRect(x: tip.x + 22, y: tip.y - 36, width: size.width + 12, height: size.height + 6)
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
            text.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) { onDismiss?() }

    deinit { timer?.invalidate() }
}
