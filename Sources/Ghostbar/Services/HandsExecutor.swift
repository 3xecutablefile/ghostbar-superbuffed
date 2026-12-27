import AppKit

@MainActor
enum HandsExecutor {
    static var synthesizing = false

    static func execute(_ action: HandsAction, capture: CaptureGeometry) -> String {
        synthesizing = true
        defer { synthesizing = false }
        switch action.kind {
        case .openApp:
            return openApp(named: action.name)
        case .openURL:
            return openURL(action.url)
        case .click:
            return click(action, capture: capture, kind: .left)
        case .doubleClick:
            return click(action, capture: capture, kind: .double)
        case .rightClick:
            return click(action, capture: capture, kind: .right)
        case .typeText:
            return typeText(action.text)
        case .hotkey, .pressKey:
            return press(action.keys)
        case .scroll:
            return scroll(action, capture: capture)
        case .wait:
            RunLoop.current.run(until: Date().addingTimeInterval(Double(action.waitMs) / 1000))
            return "Waited \(action.waitMs) ms."
        case .done:
            return action.summary.isEmpty ? "Done." : action.summary
        }
    }

    static func resolveQuartzPoint(_ action: HandsAction, capture: CaptureGeometry) -> PointD? {
        let screens = ScreenGeometryCapture.screens()
        if let rect = action.axRect {
            return PointerCoordinateMapper.axRectCenterToQuartz(rect)
        }
        if let point = action.point {
            return PointerCoordinateMapper.handsPointToQuartz(x: point.x, y: point.y, normalized: point.normalized,
                                                             capture: capture, screens: screens)
        }
        return nil
    }

    private static func openApp(named raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) {
            return launch(url, name: name)
        }
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            ($0.localizedName ?? "").localizedCaseInsensitiveCompare(name) == .orderedSame
        }) {
            app.activate(options: [.activateIgnoringOtherApps])
            return "Activated \(app.localizedName ?? name)."
        }
        let apps = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/Applications"), includingPropertiesForKeys: nil)) ?? []
        let system = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/System/Applications"), includingPropertiesForKeys: nil)) ?? []
        if let match = (apps + system).first(where: { $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return launch(match, name: name)
        }
        if let url = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: "/Applications/\(name).app")) {
            return launch(url, name: name)
        }
        return "Could not find an installed app named \(name)."
    }

    private static func launch(_ url: URL, name: String) -> String {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        return "Opened \(name)."
    }

    private static func openURL(_ raw: String) -> String {
        guard let url = HandsActionParser.sanitizedURL(raw) else { return "Only http and https URLs can be opened." }
        NSWorkspace.shared.open(url)
        return "Opened \(url.absoluteString)."
    }

    private enum ClickKind { case left, double, right }

    private static func click(_ action: HandsAction, capture: CaptureGeometry, kind: ClickKind) -> String {
        guard let point = resolveQuartzPoint(action, capture: capture) else { return "Click is missing coordinates." }
        let screens = ScreenGeometryCapture.screens()
        let appKit = PointerCoordinateMapper.axPointToAppKit(point, screens: screens)
        let clampedAppKit = PointerCoordinateMapper.clamp(appKit, screens: screens)
        let quartz = PointerCoordinateMapper.appKitPointToQuartz(clampedAppKit, screens: screens)
        ScreenHighlightOverlay.shared.dismissHighlight()
        ScreenHighlightOverlay.shared.showClickRing(at: clampedAppKit)
        let cg = CGPoint(x: quartz.x, y: quartz.y)
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: cg, mouseButton: .left)?.post(tap: .cghidEventTap)
        switch kind {
        case .left:
            postMouse(.leftMouseDown, .leftMouseUp, button: .left, at: cg, source: source, clicks: 1)
        case .double:
            postMouse(.leftMouseDown, .leftMouseUp, button: .left, at: cg, source: source, clicks: 1)
            postMouse(.leftMouseDown, .leftMouseUp, button: .left, at: cg, source: source, clicks: 2)
        case .right:
            postMouse(.rightMouseDown, .rightMouseUp, button: .right, at: cg, source: source, clicks: 1)
        }
        return "Clicked at \(Int(quartz.x)), \(Int(quartz.y))."
    }

    private static func postMouse(_ down: CGEventType, _ up: CGEventType, button: CGMouseButton, at point: CGPoint,
                                  source: CGEventSource?, clicks: Int64) {
        let downEvent = CGEvent(mouseEventSource: source, mouseType: down, mouseCursorPosition: point, mouseButton: button)
        downEvent?.setIntegerValueField(.mouseEventClickState, value: clicks)
        let upEvent = CGEvent(mouseEventSource: source, mouseType: up, mouseCursorPosition: point, mouseButton: button)
        upEvent?.setIntegerValueField(.mouseEventClickState, value: clicks)
        downEvent?.post(tap: .cghidEventTap)
        upEvent?.post(tap: .cghidEventTap)
    }

    private static func typeText(_ text: String) -> String {
        if AccessibilityBridge.insertText(text) { return "Typed \(text.count) characters." }
        let source = CGEventSource(stateID: .hidSystemState)
        var typed = 0
        for scalar in text.utf16 {
            var value = scalar
            let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
            down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &value)
            let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &value)
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            typed += 1
        }
        if typed == 0 {
            TextInjector.paste(text)
            return "Pasted text."
        }
        return "Typed \(text.count) characters."
    }

    private static func press(_ raw: String) -> String {
        guard let parsed = HandsKeyMap.parse(raw) else { return "Could not parse key \(raw)." }
        let source = CGEventSource(stateID: .hidSystemState)
        var flags: CGEventFlags = []
        if parsed.command { flags.insert(.maskCommand) }
        if parsed.option { flags.insert(.maskAlternate) }
        if parsed.control { flags.insert(.maskControl) }
        if parsed.shift { flags.insert(.maskShift) }
        if parsed.function { flags.insert(.maskSecondaryFn) }
        let down = CGEvent(keyboardEventSource: source, virtualKey: parsed.keyCode, keyDown: true)
        down?.flags = flags
        let up = CGEvent(keyboardEventSource: source, virtualKey: parsed.keyCode, keyDown: false)
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        return "Pressed \(raw)."
    }

    private static func scroll(_ action: HandsAction, capture: CaptureGeometry) -> String {
        guard let point = resolveQuartzPoint(action, capture: capture) else { return "Scroll is missing coordinates." }
        let cg = CGPoint(x: point.x, y: point.y)
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: cg, mouseButton: .left)?.post(tap: .cghidEventTap)
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                            wheel1: Int32(action.dy.rounded()), wheel2: Int32(action.dx.rounded()), wheel3: 0)
        event?.location = cg
        event?.post(tap: .cghidEventTap)
        return "Scrolled."
    }
}
