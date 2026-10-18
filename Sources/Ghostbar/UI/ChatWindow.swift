import AppKit
import WebKit

// Draw dynamically so the solid accessibility fallback follows system/overridden appearance.
private final class SolidChatBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

class ChatWindow: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 800, height: 720)
    static let minimumSize = NSSize(width: 420, height: 420)
    static let cornerRadius: CGFloat = 24
    static let pinnedLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 100)
    static let settingsLevel = NSWindow.Level(rawValue: pinnedLevel.rawValue + 1)
    let window: MovableWindow
    let webView: WKWebViewWrapper
    private let defaults: UserDefaults
    private var reducedTransparency: Bool?
    private var visibilityGeneration = UUID()
    private var statusMenuIsOpen = false
    private(set) var isHiding = false

    override convenience init() { self.init(defaults: .standard) }

    init(defaults: UserDefaults, webView suppliedWebView: WKWebViewWrapper? = nil) {
        self.defaults = defaults
        let initialFrame = Self.restoredFrame(defaults.string(forKey: "windowFrame"),
                                             visibleFrames: NSScreen.screens.map(\.visibleFrame))

        window = MovableWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = ""
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.standardWindowButton(.closeButton)?.isHidden = false
        window.standardWindowButton(.closeButton)?.toolTip = "Hide Ghostbar (⌘W or Escape)"
        window.standardWindowButton(.closeButton)?.setAccessibilityLabel("Hide Ghostbar")
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden     = true
        let pinned = defaults.object(forKey: "alwaysOnTop") as? Bool ?? true
        window.level = pinned ? Self.pinnedLevel : .normal
        window.canHide = !pinned
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false // An explicit click can focus the web input.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = false
        // Saved values are window frames, not content rects; avoid accumulating titlebar height.
        window.setFrame(initialFrame, display: false)
        window.minSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true

        webView = suppliedWebView ?? WKWebViewWrapper(frame: NSRect(origin: .zero, size: initialFrame.size), defaults: defaults)
        webView.view.autoresizingMask = [.width, .height]
        super.init()
        webView.onHideRequest = { [weak self] in self?.hideWithoutActivating() }
        webView.onSystemAccessibilityChange = { [weak self] reducedTransparency in
            self?.updateShell(reducedTransparency: reducedTransparency)
        }
        updateShell(reducedTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        webView.applyUIAppearance()
        window.delegate = self
    }

    func showWithoutActivating() {
        resetShortcutArming()
        applyWindowLevel()
        visibilityGeneration = UUID()
        isHiding = false
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !window.isVisible { window.alphaValue = animate ? 0 : 1 }
        let frame = Self.restoredFrame(NSStringFromRect(window.frame), visibleFrames: NSScreen.screens.map(\.visibleFrame))
        if frame != window.frame { window.setFrame(frame, display: false) }
        window.orderFrontRegardless()
        window.sharingType = .none
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.18 : 0
            window.animator().alphaValue = 1
        }
    }

    func hideWithoutActivating() {
        resetShortcutArming()
        guard window.isVisible, !isHiding else { return }
        isHiding = true
        let generation = UUID()
        visibilityGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.visibilityGeneration == generation else { return }
            self.window.orderOut(nil)
            self.window.alphaValue = 1
            self.isHiding = false
        }
    }

    func setAlwaysOnTop(_ enabled: Bool) {
        defaults.set(enabled, forKey: "alwaysOnTop")
        applyWindowLevel()
        if enabled && window.isVisible { window.orderFrontRegardless() }
        webView.sendAlwaysOnTop()
    }

    func setStatusMenuTracking(_ isOpen: Bool) {
        statusMenuIsOpen = isOpen
        applyWindowLevel()
    }

    private func applyWindowLevel() {
        let pinned = defaults.object(forKey: "alwaysOnTop") as? Bool ?? true
        // Application hiding is independent of stacking and hidesOnDeactivate.
        // Pinned chat survives Hide Others; our explicit orderOut paths still dismiss it.
        window.canHide = !pinned
        // Native status menus use level 101. Yield while tracking, then restore the pinned level.
        let level = statusMenuIsOpen
            ? NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1) : Self.pinnedLevel
        window.level = pinned ? level : .normal
    }

    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification)   { saveFrame() }
    func windowDidResignKey(_ notification: Notification) { resetShortcutArming() }
    func windowWillClose(_ notification: Notification) {}

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Native dismissal must not wait for WebKit or an animation completion callback.
        visibilityGeneration = UUID()
        isHiding = false
        window.orderOut(nil)
        window.alphaValue = 1
        resetShortcutArming()
        return false // Retain the chat and draft for the next opening.
    }

    private func resetShortcutArming() {
        // The global tap consumes the nonmodifier key that normally disarms the page's chords.
        webView.view.evaluateJavaScript("window.resetShortcutArming?.()", completionHandler: nil)
    }

    private func saveFrame() {
        defaults.set(NSStringFromRect(window.frame), forKey: "windowFrame")
    }

    func updateShell(reducedTransparency: Bool) {
        guard self.reducedTransparency != reducedTransparency else { return }
        self.reducedTransparency = reducedTransparency
        let firstResponder = window.firstResponder
        let restoreResponder = (firstResponder as? NSView)?.isDescendant(of: webView.view) == true
        webView.view.removeFromSuperview()
        let bounds = NSRect(origin: .zero, size: window.contentView?.bounds.size ?? window.frame.size)
        window.contentView = Self.makeShell(content: webView.view, frame: bounds, reducedTransparency: reducedTransparency)
        // Reparenting must not turn an accessibility change into a lost draft selection.
        if restoreResponder, let firstResponder { window.makeFirstResponder(firstResponder) }
    }

    static func makeShell(content: NSView, frame: NSRect, reducedTransparency: Bool) -> NSView {
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.autoresizingMask = [.width, .height]
        if !reducedTransparency {
            #if compiler(>=6.2)
            // AppKit 2685 is the macOS 26 SDK; a new compiler can still target an older SDK.
            #if canImport(AppKit, _underlyingVersion: 2685)
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView(frame: frame)
                glass.style = .regular
                glass.cornerRadius = cornerRadius
                glass.autoresizingMask = [.width, .height]
                glass.contentView = content
                return glass
            }
            #endif
            #endif
        }
        let shell: NSView
        if reducedTransparency {
            shell = SolidChatBackground(frame: frame)
        } else {
            let effect = NSVisualEffectView(frame: frame)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            shell = effect
        }
        shell.autoresizingMask = [.width, .height]
        shell.wantsLayer = true
        shell.layer?.cornerRadius = cornerRadius
        shell.layer?.masksToBounds = true
        shell.addSubview(content)
        return shell
    }

    static func restoredFrame(_ saved: String?, visibleFrames: [NSRect]) -> NSRect {
        func valid(_ rect: NSRect) -> Bool {
            [rect.origin.x, rect.origin.y, rect.width, rect.height, rect.maxX, rect.maxY].allSatisfy(\.isFinite)
                && rect.width > 100 && rect.height > 100
        }
        let screens = visibleFrames.filter(valid)
        let restored = saved.map(NSRectFromString).flatMap { valid($0) ? $0 : nil }
        var frame = restored ?? NSRect(origin: .zero, size: defaultSize)
        frame.size.width = max(minimumSize.width, frame.width)
        frame.size.height = max(minimumSize.height, frame.height)
        guard var screen = screens.first else { return frame }
        if restored != nil {
            // Keep the display with the largest overlap; a removed display falls back to the primary.
            var area: CGFloat = 0
            for candidate in screens {
                let overlap = candidate.intersection(frame)
                let candidateArea = overlap.isNull ? 0 : overlap.width * overlap.height
                if candidateArea > area { screen = candidate; area = candidateArea }
            }
        }
        frame.size.width = min(frame.width, max(minimumSize.width, screen.width))
        frame.size.height = min(frame.height, max(minimumSize.height, screen.height))
        if restored == nil || !frame.intersects(screen) {
            frame.origin = NSPoint(x: screen.midX - frame.width / 2, y: screen.midY - frame.height / 2)
        }
        frame.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
        // If a display is smaller than our minimum, keep the header reachable.
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        return frame
    }
}
