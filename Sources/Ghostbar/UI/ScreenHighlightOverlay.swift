import AppKit
import CoreText
import QuartzCore

@MainActor
final class ScreenHighlightOverlay {
    static let shared = ScreenHighlightOverlay()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var ringPanel: NSPanel?
    private var ringHideWork: DispatchWorkItem?
    private var handsPanel: NSPanel?
    private var handsCanvas: HandsPointerCanvas?
    private var handsHideWork: DispatchWorkItem?

    func highlight(appKitRect: RectD, label: String, stealth: Bool) {
        dismissHighlight()
        let screens = NSScreen.screens
        let target = NSRect(x: appKitRect.x, y: appKitRect.y, width: max(appKitRect.width, 8), height: max(appKitRect.height, 8))
        guard let screen = screens.first(where: { $0.frame.intersects(target) }) ?? NSScreen.main ?? screens.first else { return }
        let window = HighlightPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .screenSaver
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = stealth ? .none : .readOnly
        let view = HighlightCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.target = NSRect(
            x: target.origin.x - screen.frame.minX,
            y: target.origin.y - screen.frame.minY,
            width: target.width,
            height: target.height
        )
        view.label = label
        view.screenBounds = NSRect(origin: .zero, size: screen.frame.size)
        window.contentView = view
        panel = window
        window.orderFrontRegardless()
        view.startPulse()
        installKeys()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.fadeOutHighlight() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.0, execute: work)
    }

    func showClickRing(at appKitPoint: PointD) {
        dismissClickRing()
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(NSPoint(x: appKitPoint.x, y: appKitPoint.y)) })
                ?? NSScreen.main ?? screens.first else { return }
        let window = HighlightPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .screenSaver
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly
        let view = ClickRingCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.centerPoint = NSPoint(x: appKitPoint.x - screen.frame.minX, y: appKitPoint.y - screen.frame.minY)
        window.contentView = view
        ringPanel = window
        window.orderFrontRegardless()
        view.startPulse()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.dismissClickRing() }
        }
        ringHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func dismissHighlight() {
        hideWork?.cancel()
        hideWork = nil
        removeKeys()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    func dismissClickRing() {
        ringHideWork?.cancel()
        ringHideWork = nil
        ringPanel?.orderOut(nil)
        ringPanel?.contentView = nil
        ringPanel = nil
    }

    func showHandsPointerAtCurrentCursor() {
        let mouse = NSEvent.mouseLocation
        showHandsPointer(at: PointD(x: Double(mouse.x), y: Double(mouse.y)))
    }

    func showHandsPointer(at appKitPoint: PointD) {
        handsHideWork?.cancel()
        handsHideWork = nil
        ensureHandsPanel()
        handsCanvas?.pointer = localHandsPoint(appKitPoint)
        handsCanvas?.clickFlash = 0
        handsPanel?.alphaValue = 1
        handsPanel?.orderFrontRegardless()
        handsCanvas?.needsDisplay = true
    }

    func moveHandsPointer(to appKitPoint: PointD) {
        if handsPanel == nil { showHandsPointer(at: appKitPoint) }
        handsCanvas?.pointer = localHandsPoint(appKitPoint)
        handsCanvas?.needsDisplay = true
    }

    func flashHandsClick(at appKitPoint: PointD) {
        moveHandsPointer(to: appKitPoint)
        handsCanvas?.startClickFlash()
    }

    func beginHandsDragTrail(at appKitPoint: PointD) {
        moveHandsPointer(to: appKitPoint)
        handsCanvas?.dragTrail = [localHandsPoint(appKitPoint)]
        handsCanvas?.needsDisplay = true
    }

    func extendHandsDragTrail(to appKitPoint: PointD) {
        moveHandsPointer(to: appKitPoint)
        handsCanvas?.dragTrail.append(localHandsPoint(appKitPoint))
        handsCanvas?.needsDisplay = true
    }

    func endHandsDragTrail() {
        handsCanvas?.dragTrail = []
        handsCanvas?.needsDisplay = true
    }

    func fadeOutHandsPointer() {
        guard let handsPanel else { return }
        handsHideWork?.cancel()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dismissHandsPointer()
            return
        }
        handsPanel.animator().alphaValue = 0
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.dismissHandsPointer() }
        }
        handsHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    func dismissHandsPointer() {
        handsHideWork?.cancel()
        handsHideWork = nil
        handsPanel?.orderOut(nil)
        handsPanel?.contentView = nil
        handsPanel = nil
        handsCanvas = nil
    }

    func dismissAll() {
        dismissHighlight()
        dismissClickRing()
        dismissHandsPointer()
    }

    private func ensureHandsPanel() {
        if handsPanel != nil { return }
        let screens = NSScreen.screens
        guard let seed = NSScreen.main ?? screens.first else { return }
        let union = screens.reduce(seed.frame) { $0.union($1.frame) }
        let window = HighlightPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .screenSaver
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly
        let view = HandsPointerCanvas(frame: NSRect(origin: .zero, size: union.size))
        view.unionOrigin = union.origin
        window.contentView = view
        handsPanel = window
        handsCanvas = view
    }

    private func localHandsPoint(_ appKitPoint: PointD) -> NSPoint {
        let origin = handsCanvas?.unionOrigin ?? .zero
        return NSPoint(x: appKitPoint.x - origin.x, y: appKitPoint.y - origin.y)
    }

    private func fadeOutHighlight() {
        guard let panel else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dismissHighlight()
            return
        }
        panel.animator().alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            Task { @MainActor in self?.dismissHighlight() }
        }
    }

    private func installKeys() {
        removeKeys()
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { Task { @MainActor in self?.dismissHighlight() } }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in self?.dismissHighlight() }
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

private final class HighlightPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class HighlightCanvas: NSView {
    var target = NSRect.zero
    var label = ""
    var screenBounds = NSRect.zero
    private let boxLayer = CAShapeLayer()
    private let fillLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let arrowLayer = CAShapeLayer()
    private let pillLayer = CALayer()
    private let textLayer = CATextLayer()

    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        configureLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        redraw()
    }

    func startPulse() {
        redraw()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "lineWidth")
        pulse.fromValue = 2
        pulse.toValue = 6
        pulse.duration = 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ringLayer.add(pulse, forKey: "pulse")
        let glow = CABasicAnimation(keyPath: "opacity")
        glow.fromValue = 0.95
        glow.toValue = 0.45
        glow.duration = 0.7
        glow.autoreverses = true
        glow.repeatCount = .infinity
        ringLayer.add(glow, forKey: "glow")
    }

    private func configureLayers() {
        let cyan = NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 1)
        fillLayer.fillColor = cyan.withAlphaComponent(0.16).cgColor
        fillLayer.strokeColor = NSColor.clear.cgColor
        boxLayer.fillColor = NSColor.clear.cgColor
        boxLayer.strokeColor = cyan.cgColor
        boxLayer.lineWidth = 3
        boxLayer.shadowColor = cyan.cgColor
        boxLayer.shadowRadius = 8
        boxLayer.shadowOpacity = 0.9
        boxLayer.shadowOffset = .zero
        ringLayer.fillColor = NSColor.clear.cgColor
        ringLayer.strokeColor = cyan.withAlphaComponent(0.85).cgColor
        ringLayer.lineWidth = 2
        arrowLayer.fillColor = cyan.cgColor
        arrowLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        arrowLayer.lineWidth = 1
        pillLayer.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        pillLayer.cornerRadius = 11
        pillLayer.borderColor = cyan.cgColor
        pillLayer.borderWidth = 1
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        textLayer.font = CTFontCreateWithName(font.fontName as CFString, 12, nil)
        textLayer.fontSize = 12
        textLayer.foregroundColor = NSColor.white.cgColor
        textLayer.alignmentMode = .center
        textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        [ringLayer, fillLayer, boxLayer, arrowLayer, pillLayer].forEach { layer?.addSublayer($0) }
        pillLayer.addSublayer(textLayer)
    }

    private func redraw() {
        let padded = target.insetBy(dx: -6, dy: -6)
        let boxPath = CGPath(roundedRect: padded, cornerWidth: 8, cornerHeight: 8, transform: nil)
        fillLayer.path = boxPath
        boxLayer.path = boxPath
        let ringRect = padded.insetBy(dx: -8, dy: -8)
        ringLayer.frame = bounds
        ringLayer.path = CGPath(roundedRect: ringRect, cornerWidth: 12, cornerHeight: 12, transform: nil)

        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let text = label.isEmpty ? "Here" : label
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let layout = HighlightLayout.callout(
            target: RectD(x: Double(target.minX), y: Double(target.minY), width: Double(target.width), height: Double(target.height)),
            labelWidth: Double(textSize.width + 18),
            labelHeight: Double(max(textSize.height + 8, 22)),
            screen: RectD(x: 0, y: 0, width: Double(screenBounds.width), height: Double(screenBounds.height))
        )
        let pill = NSRect(x: layout.pill.x, y: layout.pill.y, width: layout.pill.width, height: layout.pill.height)
        pillLayer.frame = pill
        textLayer.frame = pill.insetBy(dx: 6, dy: 3)
        textLayer.string = text

        let arrow = CGMutablePath()
        let from = CGPoint(x: layout.arrowFrom.x, y: layout.arrowFrom.y)
        let to = CGPoint(x: layout.arrowTo.x, y: layout.arrowTo.y)
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = max(hypot(dx, dy), 1)
        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux
        arrow.move(to: to)
        arrow.addLine(to: CGPoint(x: to.x - ux * 12 + px * 6, y: to.y - uy * 12 + py * 6))
        arrow.addLine(to: CGPoint(x: from.x + px * 3, y: from.y + py * 3))
        arrow.addLine(to: CGPoint(x: from.x - px * 3, y: from.y - py * 3))
        arrow.addLine(to: CGPoint(x: to.x - ux * 12 - px * 6, y: to.y - uy * 12 - py * 6))
        arrow.closeSubpath()
        arrowLayer.path = arrow
    }
}

private final class ClickRingCanvas: NSView {
    var centerPoint = NSPoint.zero
    private let ring = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        ring.fillColor = NSColor.clear.cgColor
        ring.strokeColor = NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 0.95).cgColor
        ring.lineWidth = 3
        layer?.addSublayer(ring)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let rect = CGRect(x: centerPoint.x - 16, y: centerPoint.y - 16, width: 32, height: 32)
        ring.path = CGPath(ellipseIn: rect, transform: nil)
    }

    func startPulse() {
        layout()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 0.7
        pulse.toValue = 1.35
        pulse.duration = 0.28
        pulse.autoreverses = true
        pulse.repeatCount = 2
        ring.frame = bounds
        ring.add(pulse, forKey: "click")
    }
}

private final class HandsPointerCanvas: NSView {
    var unionOrigin = NSPoint.zero
    var pointer = NSPoint.zero
    var dragTrail: [NSPoint] = []
    var clickFlash: CGFloat = 0
    private var flashTimer: Timer?

    override var isFlipped: Bool { false }

    func startClickFlash() {
        flashTimer?.invalidate()
        clickFlash = 1
        needsDisplay = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            clickFlash = 0
            return
        }
        flashTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                self.clickFlash -= 0.12
                if self.clickFlash <= 0 {
                    self.clickFlash = 0
                    timer.invalidate()
                }
                self.needsDisplay = true
            }
        }
        if let flashTimer { RunLoop.main.add(flashTimer, forMode: .common) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if dragTrail.count >= 2 {
            let trail = NSBezierPath()
            trail.move(to: dragTrail[0])
            for point in dragTrail.dropFirst() { trail.line(to: point) }
            NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 0.28).setStroke()
            trail.lineWidth = 8
            trail.lineCapStyle = .round
            trail.stroke()
            NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 0.95).setStroke()
            trail.lineWidth = 2.5
            trail.stroke()
        }

        if clickFlash > 0 {
            let radius = 10 + (1 - clickFlash) * 18
            NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 0.85 * clickFlash).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: pointer.x - radius, y: pointer.y - radius,
                                                   width: radius * 2, height: radius * 2))
            ring.lineWidth = 2.5
            ring.stroke()
        }

        let tip = pointer
        let arrow = NSBezierPath()
        arrow.move(to: tip)
        arrow.line(to: NSPoint(x: tip.x + 13, y: tip.y - 4))
        arrow.line(to: NSPoint(x: tip.x + 8, y: tip.y - 6))
        arrow.line(to: NSPoint(x: tip.x + 16, y: tip.y - 20))
        arrow.line(to: NSPoint(x: tip.x + 11, y: tip.y - 22))
        arrow.line(to: NSPoint(x: tip.x + 4, y: tip.y - 9))
        arrow.close()
        NSColor(calibratedRed: 0.18, green: 0.82, blue: 1.0, alpha: 0.95).setFill()
        arrow.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        arrow.lineWidth = 1
        arrow.stroke()
    }

    deinit { flashTimer?.invalidate() }
}
