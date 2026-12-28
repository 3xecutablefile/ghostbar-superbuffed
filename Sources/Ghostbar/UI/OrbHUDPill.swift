import AppKit
import QuartzCore

@MainActor
final class OrbHUDPill {
    private var machine = OrbHUDMachine()
    private var panel: NSPanel?
    private var content: OrbHUDView?
    private var idleArmed = false
    private var fadeWork: DispatchWorkItem?

    var phase: OrbHUDPhase { machine.phase }

    func setIdleArmed(_ armed: Bool) {
        idleArmed = armed
        if machine.phase == .idle {
            if armed { present() } else { hidePanel() }
        }
    }

    func startListening() {
        fadeWork?.cancel()
        machine.startListening()
        present()
    }

    func setLevel(_ level: Double) {
        machine.updateLevel(level)
        content?.apply(machine.phase, idleArmed: idleArmed)
    }

    func setTranscript(_ transcript: String) {
        machine.updateTranscript(transcript)
        present()
    }

    func beginWorking(_ status: String) {
        fadeWork?.cancel()
        if machine.phase == .idle { machine.startListening() }
        machine.beginWorking(status)
        present()
    }

    func beginSpeaking() {
        fadeWork?.cancel()
        if machine.phase == .idle { machine.startListening() }
        machine.beginSpeaking()
        present()
    }

    func finish(_ message: String, fadeAfter: TimeInterval = 2.5) {
        fadeWork?.cancel()
        if machine.phase == .idle { machine.startListening() }
        machine.finish(message)
        present()
        let work = DispatchWorkItem { [weak self] in
            self?.returnToIdle()
        }
        fadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeAfter, execute: work)
    }

    func hide() {
        fadeWork?.cancel()
        fadeWork = nil
        machine.reset()
        if idleArmed {
            present()
        } else {
            hidePanel()
        }
    }

    private func returnToIdle() {
        machine.reset()
        if idleArmed {
            present()
        } else {
            fadeOutAndHide()
        }
    }

    private func present() {
        ensurePanel()
        content?.apply(machine.phase, idleArmed: idleArmed)
        place()
        panel?.alphaValue = 1
        panel?.orderFrontRegardless()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
    }

    private func fadeOutAndHide() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.machine.phase == .idle, !self.idleArmed else { return }
                self.panel?.orderOut(nil)
                self.panel?.alphaValue = 1
            }
        }
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = OrbHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.level = NSWindow.Level(rawValue: ChatWindow.pinnedLevel.rawValue + 3)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly

        let view = OrbHUDView(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
        window.contentView = view
        panel = window
        content = view
    }

    private func place() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let idleOnly = machine.phase == .idle
        let width: CGFloat
        if idleOnly {
            width = 52
        } else {
            let label = machine.phase.label
            width = min(460, max(220, CGFloat(label.count) * 7.2 + 78))
        }
        let height: CGFloat = idleOnly ? 52 : 40
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 0)
        let x = screen.frame.midX - width / 2
        let y = top - height - (idleOnly ? 8 : 10)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
        content?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        content?.layoutLayers()
    }
}

private final class OrbHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class OrbHUDView: NSView {
    private var phase: OrbHUDPhase = .idle
    private var idleArmed = false
    private let capsule = CALayer()
    private let orb = CALayer()
    private let glow = CALayer()
    private let ringA = CAShapeLayer()
    private let ringB = CAShapeLayer()
    private let synapse = CAShapeLayer()
    private var bars: [CALayer] = []
    private let labelLayer = CATextLayer()
    private var timer: Timer?
    private var tick: CGFloat = 0
    private var level: Double = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupLayers()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.animate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { timer?.invalidate() }

    func apply(_ phase: OrbHUDPhase, idleArmed: Bool) {
        self.phase = phase
        self.idleArmed = idleArmed
        if case .listening(_, let value) = phase { level = value }
        layoutLayers()
        refreshAppearance()
    }

    func layoutLayers() {
        let bounds = self.bounds
        capsule.frame = bounds
        capsule.cornerRadius = bounds.height / 2
        let orbSize: CGFloat = phase == .idle ? 28 : 22
        let orbX: CGFloat = phase == .idle ? (bounds.midX - orbSize / 2) : 10
        let orbY = bounds.midY - orbSize / 2
        glow.frame = CGRect(x: orbX - 6, y: orbY - 6, width: orbSize + 12, height: orbSize + 12)
        glow.cornerRadius = glow.bounds.width / 2
        orb.frame = CGRect(x: orbX, y: orbY, width: orbSize, height: orbSize)
        orb.cornerRadius = orbSize / 2
        ringA.frame = orb.frame.insetBy(dx: -3, dy: -3)
        ringB.frame = orb.frame.insetBy(dx: -6, dy: -6)
        synapse.frame = orb.frame
        ringA.path = CGPath(ellipseIn: ringA.bounds.insetBy(dx: 1, dy: 1), transform: nil)
        ringB.path = CGPath(ellipseIn: ringB.bounds.insetBy(dx: 1, dy: 1), transform: nil)
        layoutBars()
        let labelX = orb.frame.maxX + 10
        labelLayer.frame = CGRect(x: labelX, y: bounds.midY - 9, width: max(0, bounds.width - labelX - 12), height: 18)
        labelLayer.string = phase == .idle ? "" : phase.label
    }

    private func setupLayers() {
        guard let root = layer else { return }
        capsule.backgroundColor = NSColor.black.withAlphaComponent(0.92).cgColor
        capsule.masksToBounds = false
        root.addSublayer(capsule)

        glow.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.28, blue: 0.28, alpha: 0.32).cgColor
        glow.shadowColor = NSColor.systemRed.cgColor
        glow.shadowRadius = 10
        glow.shadowOpacity = 0.9
        glow.shadowOffset = .zero
        root.addSublayer(glow)

        orb.backgroundColor = NSColor(calibratedRed: 0.92, green: 0.18, blue: 0.22, alpha: 1).cgColor
        orb.shadowColor = NSColor.systemRed.cgColor
        orb.shadowRadius = 8
        orb.shadowOpacity = 0.85
        orb.shadowOffset = .zero
        root.addSublayer(orb)

        for ring in [ringA, ringB] {
            ring.fillColor = nil
            ring.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
            ring.lineWidth = 1.4
            ring.lineCap = .round
            ring.strokeStart = 0.08
            ring.strokeEnd = 0.78
            root.addSublayer(ring)
        }

        synapse.strokeColor = NSColor.white.cgColor
        synapse.fillColor = nil
        synapse.lineWidth = 1.1
        synapse.lineJoin = .round
        root.addSublayer(synapse)

        for _ in 0..<8 {
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            bar.cornerRadius = 1.2
            root.addSublayer(bar)
            bars.append(bar)
        }

        labelLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        labelLayer.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        labelLayer.fontSize = 13
        labelLayer.foregroundColor = NSColor.white.cgColor
        labelLayer.truncationMode = .end
        labelLayer.alignmentMode = .left
        root.addSublayer(labelLayer)
        refreshAppearance()
    }

    private func layoutBars() {
        let baseX = max(orb.frame.maxX + 8, bounds.width - 74)
        for (index, bar) in bars.enumerated() {
            let x = baseX + CGFloat(index) * 7
            bar.frame = CGRect(x: x, y: bounds.midY - 4, width: 2.4, height: 8)
        }
    }

    private func refreshAppearance() {
        let idleOnly = phase == .idle
        capsule.isHidden = idleOnly
        labelLayer.isHidden = idleOnly
        let listening = phase.showsWaveform
        bars.forEach { $0.isHidden = !listening }
        ringA.isHidden = !phase.showsRings
        ringB.isHidden = !phase.showsRings
        synapse.isHidden = !phase.showsSynapses
        orb.isHidden = phase.showsRings
        glow.isHidden = false
        if idleOnly && !idleArmed {
            capsule.isHidden = true
        }
    }

    private func animate() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        tick += reduceMotion ? 0 : 0.16
        if tick > .pi * 2 { tick -= .pi * 2 }

        if phase.showsBreathing || phase.showsWaveform || phase == .done(message: phase.label) {
            let scale = reduceMotion ? 1 : (0.90 + 0.12 * abs(sin(tick)))
            orb.transform = CATransform3DMakeScale(scale, scale, 1)
            glow.opacity = Float(0.45 + 0.40 * abs(sin(tick * 0.8)))
        } else {
            orb.transform = CATransform3DIdentity
            glow.opacity = 0.8
        }

        if phase.showsRings {
            let spin = reduceMotion ? 0 : tick * 2.4
            ringA.transform = CATransform3DMakeRotation(spin, 0, 0, 1)
            ringB.transform = CATransform3DMakeRotation(-spin * 1.15, 0, 0, 1)
        } else {
            ringA.transform = CATransform3DIdentity
            ringB.transform = CATransform3DIdentity
        }

        if phase.showsSynapses {
            synapse.path = synapsePath(in: synapse.bounds, time: tick)
            synapse.opacity = Float(0.55 + 0.45 * abs(sin(tick * 3)))
        }

        if phase.showsWaveform {
            for (index, bar) in bars.enumerated() {
                let wave = reduceMotion ? 0.45 : abs(sin(Double(tick) * 1.8 + Double(index) * 0.55))
                let amplitude = max(0.12, level)
                let height = 5 + CGFloat(amplitude * wave) * 16
                bar.frame.size.height = height
                bar.frame.origin.y = bounds.midY - height / 2
            }
        }
    }

    private func synapsePath(in rect: CGRect, time: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let cx = rect.midX
        let cy = rect.midY
        let points = 7
        for index in 0..<points {
            let angle = CGFloat(index) / CGFloat(points) * .pi * 2 + time
            let radius = rect.width * (0.18 + 0.22 * abs(sin(time * 2 + CGFloat(index))))
            let point = CGPoint(x: cx + cos(angle) * radius, y: cy + sin(angle) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: cx, y: cy))
            path.move(to: point)
        }
        return path
    }
}
