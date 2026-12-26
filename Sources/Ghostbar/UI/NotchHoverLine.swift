import AppKit

@MainActor
final class NotchHoverLine {
    var onTrigger: (() -> Void)?
    var onOpenTasks: (() -> Void)?

    private var panel: NSPanel?
    private var line: HoverLineView?
    private var timer: Timer?
    private var hovering = false
    private var enabled = true
    private var stealth = true
    private var screen: NSScreen?

    func start() {
        reload()
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        tick()
    }

    func stop() {
        stopTimer()
        panel?.orderOut(nil)
        panel = nil
        line = nil
        hovering = false
    }

    func reload() {
        let settings = OpenSuiteConfig.snapshot(from: .standard)
        enabled = settings.notchHoverLineEnabled
        stealth = settings.stealthMode
        if !enabled {
            panel?.orderOut(nil)
        } else {
            ensurePanel()
            applySharing()
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard enabled else { return }
        ensurePanel()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        self.screen = screen
        let mouse = NSEvent.mouseLocation
        let frame = RectD(x: Double(screen.frame.minX), y: Double(screen.frame.minY),
                          width: Double(screen.frame.width), height: Double(screen.frame.height))
        let notchWidth = notchWidth(on: screen)
        let near = NotchHoverLayout.isNearNotch(mouseX: Double(mouse.x), mouseY: Double(mouse.y),
                                                screen: frame, notchWidth: notchWidth, proximity: 86)
        if near != hovering {
            hovering = near
            animate(on: screen, notchWidth: notchWidth)
        } else {
            place(on: screen, notchWidth: notchWidth, animated: false)
        }
        panel?.orderFrontRegardless()
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = HoverPanel(contentRect: NSRect(x: 0, y: 0, width: 40, height: 18),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.level = ChatWindow.pinnedLevel
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = false
        let view = HoverLineView(frame: NSRect(x: 0, y: 0, width: 40, height: 18))
        view.onClick = { [weak self] in self?.onTrigger?() }
        view.onOpenTasks = { [weak self] in self?.onOpenTasks?() }
        window.contentView = view
        panel = window
        line = view
        applySharing()
    }

    private func applySharing() {
        panel?.sharingType = stealth ? .none : .readOnly
    }

    private func animate(on screen: NSScreen, notchWidth: Double) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        place(on: screen, notchWidth: notchWidth, animated: !reduce)
        line?.setHovering(hovering, animated: !reduce)
    }

    private func place(on screen: NSScreen, notchWidth: Double, animated: Bool) {
        guard let panel else { return }
        let width = NotchHoverLayout.lineWidth(hovering: hovering, notchWidth: notchWidth) + 28
        let height = 18.0
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 0)
        let x = screen.frame.midX - width / 2
        let y = top - height - 1
        let frame = NSRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        line?.frame = NSRect(origin: .zero, size: frame.size)
        line?.needsDisplay = true
    }

    private func notchWidth(on screen: NSScreen) -> Double {
        if #available(macOS 12.0, *) {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            if left > 0 && right > 0 {
                return max(120, Double(screen.frame.width - left - right))
            }
        }
        return 168
    }
}

private final class HoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class HoverLineView: NSView {
    var onClick: (() -> Void)?
    var onOpenTasks: (() -> Void)?
    private var hovering = false
    private var currentWidth = NotchHoverLayout.idleWidth

    override var isFlipped: Bool { false }

    func setHovering(_ hovering: Bool, animated: Bool) {
        self.hovering = hovering
        currentWidth = NotchHoverLayout.lineWidth(hovering: hovering, notchWidth: 180)
        needsDisplay = true
        _ = animated
    }

    override func draw(_ dirtyRect: NSRect) {
        let width = hovering ? max(bounds.width - 28, NotchHoverLayout.idleWidth) : NotchHoverLayout.idleWidth
        let height = hovering ? 3.0 : 2.0
        let rect = NSRect(x: (bounds.width - width) / 2, y: bounds.height - height - 2, width: width, height: height)
        let path = NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2)
        NSColor.white.withAlphaComponent(hovering ? 0.96 : 0.55).setFill()
        path.fill()
        if hovering {
            let chevron = NSBezierPath()
            let cx = bounds.midX
            chevron.move(to: NSPoint(x: cx - 4, y: 5))
            chevron.line(to: NSPoint(x: cx, y: 1.5))
            chevron.line(to: NSPoint(x: cx + 4, y: 5))
            NSColor.white.withAlphaComponent(0.8).setStroke()
            chevron.lineWidth = 1.2
            chevron.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if hovering && point.y < 8 {
            onOpenTasks?()
        } else {
            onClick?()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
