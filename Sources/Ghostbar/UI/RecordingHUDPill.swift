import AppKit

@MainActor
final class RecordingHUDPill {
    private var machine = RecordingHUDMachine()
    private var panel: NSPanel?
    private var content: RecordingHUDView?
    private var smoothedLevel = 0.0

    var phase: RecordingHUDPhase { machine.phase }

    func startListening() {
        machine.startListening()
        smoothedLevel = 0
        present()
    }

    func setLevel(_ level: Double) {
        let clamped = RecordingHUDMachine.clamp(level)
        smoothedLevel = smoothedLevel * 0.55 + clamped * 0.45
        machine.updateLevel(smoothedLevel)
        content?.apply(machine.phase)
    }

    func beginTranscribing() {
        machine.beginTranscribing()
        present()
    }

    func beginWorking() {
        machine.beginWorking()
        present()
    }

    func hide() {
        machine.finish()
        smoothedLevel = 0
        panel?.orderOut(nil)
        panel = nil
        content = nil
    }

    private func present() {
        ensurePanel()
        content?.apply(machine.phase)
        place()
        panel?.orderFrontRegardless()
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = RecordingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.level = NSWindow.Level(rawValue: ChatWindow.pinnedLevel.rawValue + 2)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly

        let view = RecordingHUDView(frame: NSRect(x: 0, y: 0, width: 248, height: 36))
        window.contentView = view
        panel = window
        content = view
    }

    private func place() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let listening: Bool
        if case .listening = machine.phase { listening = true } else { listening = false }
        let width: CGFloat = listening ? 268 : 196
        let height: CGFloat = 36
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 0)
        let x = screen.frame.midX - width / 2
        let y = top - height - 10
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
        content?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        content?.needsDisplay = true
    }
}

private final class RecordingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class RecordingHUDView: NSView {
    private var phase: RecordingHUDPhase = .idle
    private var pulse: CGFloat = 0
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.86).cgColor
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { timer?.invalidate() }

    func apply(_ phase: RecordingHUDPhase) {
        self.phase = phase
        needsDisplay = true
    }

    private func tick() {
        pulse += 0.18
        if pulse > .pi * 2 { pulse -= .pi * 2 }
        if case .listening = phase { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let inset = bounds.insetBy(dx: 12, dy: 8)
        var x = inset.minX

        if case .listening = phase {
            let pulseScale = reduceMotion ? 1 : (0.72 + 0.28 * abs(sin(pulse)))
            let radius: CGFloat = 5.5 * pulseScale
            let dot = NSRect(x: x, y: bounds.midY - radius, width: radius * 2, height: radius * 2)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dot).fill()
            x += 18
        }

        let label = phase.label as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: x, y: bounds.midY - size.height / 2), withAttributes: attributes)
        x += size.width + 12

        if case .listening(let level) = phase {
            let bars = 9
            let available = max(36, bounds.maxX - 12 - x)
            let gap: CGFloat = 3
            let barWidth = max(2.5, (available - gap * CGFloat(bars - 1)) / CGFloat(bars))
            for index in 0..<bars {
                let wave = reduceMotion ? 0.45 : abs(sin(Double(pulse) * 1.7 + Double(index) * 0.55))
                let amplitude = max(0.12, level)
                let height = 6 + CGFloat(amplitude * wave) * 16
                let bar = NSRect(
                    x: x + CGFloat(index) * (barWidth + gap),
                    y: bounds.midY - height / 2,
                    width: barWidth,
                    height: height
                )
                NSColor.white.withAlphaComponent(0.92).setFill()
                NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            }
        }
    }
}
