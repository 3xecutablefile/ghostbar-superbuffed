// Swift / macOS 13+: invisible native shell and real WK bridge, isolated defaults, no networking.
// swiftc -target "$(uname -m)-apple-macosx13.0" Sources/Ghostbar/*/*.swift Checks/WindowUICheck.swift -o .build/checks/window-ui && .build/checks/window-ui
import AppKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

private final class MenuLevelFixture: NSObject, NSMenuDelegate {
    var expectedParentLevel: () -> Int = { 0 }
    var onOpen: ((NSMenu) -> Void)?
    var onClose: ((NSMenu) -> Void)?
    var checked = false

    func menuWillOpen(_ menu: NSMenu) {
        onOpen?(menu)
        CFRunLoopPerformBlock(CFRunLoopGetMain(), RunLoop.Mode.eventTracking.rawValue as CFString) {
            let parentLevel = self.expectedParentLevel()
            assert(NSApp.windows.contains { $0.isVisible && $0.level.rawValue > parentLevel },
                   "Native menu did not appear above level \(parentLevel)")
            self.checked = true
            menu.cancelTracking()
        }
    }

    func menuDidClose(_ menu: NSMenu) { onClose?(menu) }
}

private final class WindowFixture: WKWebViewWrapper {
    var initialized = false

    override func loadHTML() {}
    override func fetchModels() { assertionFailure("Unexpected network path") }
    override func checkWhisperInstall() {}
    override func sendSavedModel() {}
    override func sendShortcut() {}
    override func sendCaptureShortcut() {}
    override func sendScreenshotPrompt() {}

    override func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        super.userContentController(controller, didReceive: message)
        if message.name == "initModel" { initialized = true }
    }

    func loadFixture() {
        view.loadHTMLString("""
        <!doctype html><html><body><input id="draft"><script>
        window.settingsLog = []; window.accessibilityLog = []; window.previewLog = [];
        window.imported = []; window.errors = []; window.importing = false;
        window.setUISettings = value => settingsLog.push(value);
        window.setSystemAccessibility = value => accessibilityLog.push(value);
        window.setAlwaysOnTopState = value => window.pinned = value;
        window.onAttachmentPreview = value => previewLog.push(value);
        window.onAttachmentError = value => errors.push(value);
        window.receiveAttachments = value => imported.push(...value);
        window.setAttachmentImporting = value => window.importing = value;
        window.shortcutResets = 0;
        window.resetShortcutArming = () => shortcutResets++;
        window.webkit.messageHandlers.initModel.postMessage({});
        </script></body></html>
        """, baseURL: nil)
    }
}

@main
struct WindowUICheck {
    @MainActor static func main() async throws {
        isolateBackendConfiguration()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let suite = "Ghostbar.WindowUICheck." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        checkSettings(defaults)
        checkFrames()
        checkShells()

        let fixture = WindowFixture(defaults: defaults)
        defer { fixture.view.configuration.userContentController.removeAllScriptMessageHandlers() }
        let chat = ChatWindow(defaults: defaults, webView: fixture)
        defer { chat.window.close() }
        assert(!chat.window.isVisible && !chat.window.isKeyWindow && !chat.window.isMainWindow)
        assert(chat.window.styleMask.contains(.nonactivatingPanel))
        assert(chat.window.canBecomeKey && !chat.window.canBecomeMain && !chat.window.hidesOnDeactivate)
        assert(!chat.window.isMovableByWindowBackground && !chat.window.becomesKeyOnlyIfNeeded)
        assert(chat.window.standardWindowButton(.closeButton)?.isHidden == false)
        assert(chat.window.minSize == NSSize(width: 420, height: 420))
        let expectedFrame = ChatWindow.restoredFrame(nil, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        assert(chat.window.frame.size == expectedFrame.size && abs(chat.window.frame.minX - expectedFrame.minX) <= 1
               && abs(chat.window.frame.minY - expectedFrame.minY) <= 1, "Frame \(chat.window.frame), expected \(expectedFrame)")
        assert(chat.window.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary])
        assert(chat.window.level.rawValue == NSWindow.Level.screenSaver.rawValue + 100)
        assert(!chat.window.canHide)
        assert(!chat.window.isOpaque && chat.window.backgroundColor == .clear)
        assert(ChatWindow.settingsLevel.rawValue > chat.window.level.rawValue)
        assert(fixture.view.value(forKey: "drawsBackground") as? Bool == false)
        assert(chat.window.appearance?.name == .darkAqua)
        chat.setAlwaysOnTop(false)
        assert(chat.window.level == .normal && !defaults.bool(forKey: "alwaysOnTop"))
        assert(chat.window.canHide)
        chat.setAlwaysOnTop(true)
        assert(chat.window.level.rawValue == NSWindow.Level.screenSaver.rawValue + 100 && defaults.bool(forKey: "alwaysOnTop"))
        chat.setStatusMenuTracking(true)
        assert(chat.window.level.rawValue < NSWindow.Level.popUpMenu.rawValue && defaults.bool(forKey: "alwaysOnTop"))
        chat.setAlwaysOnTop(false)
        chat.setStatusMenuTracking(false)
        assert(chat.window.level == .normal)
        chat.setAlwaysOnTop(true)
        chat.setStatusMenuTracking(true)
        chat.setStatusMenuTracking(false)
        assert(chat.window.level.rawValue == NSWindow.Level.screenSaver.rawValue + 100)
        chat.window.dragFromHeader() // No native mouse-down: a bridge request cannot invent a drag.

        fixture.loadFixture()
        try await wait { fixture.initialized }
        try await wait { try await fixture.view.evaluateJavaScript("settingsLog.length === 1 && accessibilityLog.length === 1") as? Bool == true }
        try await checkJS(fixture, "settingsLog.length === 1 && settingsLog[0].appearance === 'dark' && settingsLog[0].textScale === 1.25 && settingsLog[0].sendWithCommand === true")
        try await checkJS(fixture, "accessibilityLog.length === 1 && Object.keys(accessibilityLog[0]).sort().join(',') === 'increasedContrast,reducedMotion,reducedTransparency' && Object.values(accessibilityLog[0]).every(v => typeof v === 'boolean')")
        chat.hideWithoutActivating()
        chat.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: chat.window))
        try await wait { try await fixture.view.evaluateJavaScript("shortcutResets === 2") as? Bool == true }

        for appearance in ["light", "system", "dark"] {
            let expectedCount = try await fixture.view.evaluateJavaScript("settingsLog.length") as! Int
            _ = try await fixture.view.evaluateJavaScript("window.webkit.messageHandlers.saveUISettings.postMessage({textScale: 1.5, appearance: '\(appearance)', sendWithCommand: false}); true")
            try await wait { try await fixture.view.evaluateJavaScript("settingsLog.length") as? Int == expectedCount + 1 }
            let expected: NSAppearance.Name? = appearance == "system" ? nil : (appearance == "light" ? .aqua : .darkAqua)
            assert(chat.window.appearance?.name == expected)
            assert(ChatUISettings(defaults: defaults).appearance == appearance)
        }
        _ = try await fixture.view.evaluateJavaScript("window.webkit.messageHandlers.saveUISettings.postMessage({textScale: true, appearance: 'light', sendWithCommand: 1}); window.webkit.messageHandlers.dragWindow.postMessage({x: -99999, y: 99999}); true")
        await drain()
        assert(ChatUISettings(defaults: defaults).textScale == 1.5 && chat.window.appearance?.name == .darkAqua)
        assert(!chat.window.isVisible && !chat.window.isKeyWindow)
        try await checkJS(fixture, "settingsLog.length === 4")

        var shellNotifications = 0
        fixture.onSystemAccessibilityChange = { reduced in
            shellNotifications += 1
            chat.updateShell(reducedTransparency: reduced)
        }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try await wait { try await fixture.view.evaluateJavaScript("accessibilityLog.length") as? Int == 2 }
        assert(shellNotifications == 1)
        chat.updateShell(reducedTransparency: true)
        assert(!(chat.window.contentView is NSVisualEffectView))
        assert(fixture.view.superview === chat.window.contentView)
        assert(chat.window.contentView?.layer?.cornerRadius == 24)
        chat.updateShell(reducedTransparency: false)
        assert(fixture.view.window === chat.window)
        assert(!chat.window.isVisible && !chat.window.isKeyWindow)
        let resized = NSRect(x: chat.window.frame.minX, y: chat.window.frame.minY, width: 700, height: 560)
        chat.window.setFrame(resized, display: false)
        chat.window.contentView?.layoutSubtreeIfNeeded()
        assert(fixture.view.bounds.size == chat.window.contentView?.bounds.size)
        chat.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: chat.window))
        assert(NSRectFromString(defaults.string(forKey: "windowFrame")!) == chat.window.frame)
        let restoredFixture = WindowFixture(defaults: defaults)
        let restoredChat = ChatWindow(defaults: defaults, webView: restoredFixture)
        assert(restoredChat.window.frame == chat.window.frame && !restoredChat.window.isVisible)
        assert(restoredChat.window.level == chat.window.level)
        assert(!restoredChat.window.canHide)
        restoredFixture.view.configuration.userContentController.removeAllScriptMessageHandlers()
        restoredChat.window.close()
        defaults.set(false, forKey: "alwaysOnTop")
        let unpinnedFixture = WindowFixture(defaults: defaults)
        let unpinnedChat = ChatWindow(defaults: defaults, webView: unpinnedFixture)
        assert(unpinnedChat.window.level == .normal && !unpinnedChat.window.isVisible)
        assert(unpinnedChat.window.canHide)
        unpinnedFixture.view.configuration.userContentController.removeAllScriptMessageHandlers()
        unpinnedChat.window.close()
        defaults.set(true, forKey: "alwaysOnTop")

        let image = try imageFixture()
        fixture.importAttachments { _, _ in [image] }
        try await wait { try await fixture.view.evaluateJavaScript("imported.length === 1 && !importing") as? Bool == true }
        _ = try await fixture.view.evaluateJavaScript("window.webkit.messageHandlers.previewAttachment.postMessage('\(image.id)'); true")
        try await wait { try await fixture.view.evaluateJavaScript("previewLog.length") as? Int == 1 }
        try await checkJS(fixture, "Object.keys(previewLog[0]).sort().join(',') === 'dataURL,id,kind,name' && previewLog[0].kind === 'image' && previewLog[0].name === imported[0].name && previewLog[0].dataURL.length > imported[0].preview.length")
        let dataURL = try await fixture.view.evaluateJavaScript("previewLog[0].dataURL") as! String
        let fullBytes = Data(base64Encoded: String(dataURL.dropFirst("data:image/png;base64,".count)))!
        assert(fullBytes == image.bytes)
        let source = CGImageSourceCreateWithData(fullBytes as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
        assert(properties[kCGImagePropertyPixelWidth] as? Int == 2048)
        fixture.previewAttachment("missing")
        try await wait { try await fixture.view.evaluateJavaScript("errors.length") as? Int == 1 }
        fixture.clearChat()
        fixture.previewAttachment(image.id)
        try await wait { try await fixture.view.evaluateJavaScript("errors.length") as? Int == 2 }
        try await checkJS(fixture, "previewLog.length === 1")

        // Removing the existing strong WebKit handlers allows the observer's deinit cleanup.
        weak var releasedFixture: WindowFixture?
        autoreleasepool {
            let temporary = WindowFixture(defaults: defaults)
            releasedFixture = temporary
            temporary.view.configuration.userContentController.removeAllScriptMessageHandlers()
        }
        await drain()
        assert(releasedFixture == nil)
        if CommandLine.arguments.contains("--window-motion") {
            print("Checking native windows, modal Settings, menus, and attachment sheets.")
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            chat.showWithoutActivating()
            try await Task.sleep(nanoseconds: 300_000_000)
            assert(chat.window.isVisible && abs(chat.window.alphaValue - 1) < 0.01 && !chat.window.isKeyWindow)
            assert(chat.window.level.rawValue == NSWindow.Level.screenSaver.rawValue + 100)
            let windowInfo = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(chat.window.windowNumber)) as? [[String: Any]]
            assert(windowInfo?.first?[kCGWindowLayer as String] as? Int == ChatWindow.pinnedLevel.rawValue,
                   "Window Server did not apply the requested overlay level")
            chat.hideWithoutActivating()
            try await Task.sleep(nanoseconds: 40_000_000)
            chat.showWithoutActivating()
            try await Task.sleep(nanoseconds: 300_000_000)
            assert(chat.window.isVisible && !chat.isHiding && abs(chat.window.alphaValue - 1) < 0.01, "A stale hide animation closed the reopened window")
            chat.hideWithoutActivating()
            try await Task.sleep(nanoseconds: 300_000_000)
            assert(!chat.window.isVisible && !chat.isHiding && chat.window.alphaValue == 1)
            assert(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmost, "Window animation stole application focus")
            print("Native show/hide and rapid reopen animations passed without activating Ghostbar.")
            // Exercise only this check process's AppKit hiding, without another application.
            // An unpinned control establishes that hide actually removes windows on this host.
            for pinned in [false, true] {
                NSApp.unhideWithoutActivation()
                chat.setAlwaysOnTop(pinned)
                chat.showWithoutActivating()
                try await Task.sleep(nanoseconds: 250_000_000)
                NSApp.hide(nil)
                try await Task.sleep(nanoseconds: 150_000_000)
                assert(NSApp.isHidden, "Application hiding was not exercised")
                let onScreen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
                let listed = onScreen.contains { $0[kCGWindowNumber as String] as? Int == chat.window.windowNumber }
                assert(chat.window.isVisible == pinned && listed == pinned,
                       "Pin must control whether application hiding removes chat from the screen")
                if pinned {
                    chat.window.performClose(nil)
                    assert(!chat.window.isVisible, "Explicit close must work while the application is hidden")
                    chat.showWithoutActivating()
                    try await Task.sleep(nanoseconds: 250_000_000)
                    assert(chat.window.isVisible && !chat.window.isKeyWindow,
                           "Pinned chat must reopen without activating its hidden application")
                    chat.hideWithoutActivating()
                    try await Task.sleep(nanoseconds: 250_000_000)
                    assert(!chat.window.isVisible && !chat.isHiding, "Toggle hide must still dismiss pinned chat")
                }
                // Remove it from the application's hidden-window list before subsequent checks.
                NSApp.unhideWithoutActivation()
                chat.window.performClose(nil)
            }
            assert(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmost,
                   "Application hiding checks stole focus")
            print("PASS: pinned chat survives application hiding; unpinned chat hides; explicit close/toggle/reopen work.")
            chat.showWithoutActivating()
            assert(chat.window.standardWindowButton(.closeButton)?.isHiddenOrHasHiddenAncestor == false)
            chat.window.standardWindowButton(.closeButton)?.performClick(nil)
            assert(!chat.window.isVisible && !chat.isHiding, "Native close button must hide immediately")
            for (key, code, modifiers) in [("\u{1b}", UInt16(53), NSEvent.ModifierFlags()),
                                           ("w", UInt16(13), NSEvent.ModifierFlags.command)] {
                chat.showWithoutActivating()
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                    timestamp: 0, windowNumber: chat.window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
                if modifiers == .command { assert(chat.window.performKeyEquivalent(with: event)) }
                else { chat.window.sendEvent(event) }
                assert(!chat.window.isVisible && !chat.isHiding, "Native dismissal must not wait for the page")
            }
            print("PASS: native close button, Escape and Command+W hide immediately without WebKit.")
            chat.showWithoutActivating()
            let settings = SettingsPanel(contentRect: NSRect(x: 40, y: 40, width: 440, height: 240),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
            settings.isReleasedWhenClosed = false
            settings.level = ChatWindow.settingsLevel
            let picker = PrivateDropdown()
            settings.contentView?.addSubview(picker.button)
            picker.items = ["fixture-model", "another-model"]
            settings.orderFrontRegardless()
            picker.toggle()
            let dropdown = settings.childWindows?.first
            assert(dropdown?.isVisible == true && dropdown!.level.rawValue > settings.level.rawValue,
                   "Dropdown level \(String(describing: dropdown?.level.rawValue)), Settings \(settings.level.rawValue), visible \(String(describing: dropdown?.isVisible))")
            assert(settings.level.rawValue > chat.window.level.rawValue)
            picker.close()
            assert(settings.childWindows?.isEmpty != false)
            // A plain NSPanel is demoted to level 8 when its modal session begins.
            var checkedModal = false
            let backendPopup = NSPopUpButton(frame: NSRect(x: 20, y: 70, width: 220, height: 32))
            backendPopup.addItems(withTitles: ["Provider A", "Provider B"])
            settings.contentView?.addSubview(backendPopup)
            let backendMenu = MenuLevelFixture()
            backendMenu.expectedParentLevel = { settings.level.rawValue }
            backendPopup.menu?.delegate = backendMenu
            CFRunLoopPerformBlock(CFRunLoopGetMain(), RunLoop.Mode.modalPanel.rawValue as CFString) {
                assert(settings.level.rawValue > chat.window.level.rawValue, "Modal Settings fell below pinned chat")
                picker.toggle()
                assert(settings.childWindows?.first?.level.rawValue ?? 0 > settings.level.rawValue)
                picker.close()
                backendPopup.performClick(nil)
                assert(backendMenu.checked)
                checkedModal = true
                settings.performClose(nil)
            }
            NSApp.runModal(for: settings)
            assert(checkedModal && NSApp.modalWindow !== settings && !settings.isVisible,
                   "Closing Settings must end its modal session")
            print("PASS: modal Settings and its native/provider model menus remain above pinned chat.")
            settings.close()
            let appDelegate = AppDelegate()
            appDelegate.chatWindow = chat
            let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            appDelegate.statusItem = statusItem
            statusItem.button?.title = "Ghostbar Check"
            appDelegate.buildMenu()
            let statusMenu = MenuLevelFixture()
            statusMenu.expectedParentLevel = { chat.window.level.rawValue }
            statusMenu.onOpen = { menu in
                appDelegate.menuWillOpen(menu)
                let trackingMenu = statusItem.menu
                for _ in 0..<3 { appDelegate.buildMenu() }
                assert(statusItem.menu === trackingMenu, "Availability refresh replaced a tracking status menu")
            }
            statusMenu.onClose = { appDelegate.menuDidClose($0) }
            statusItem.menu?.delegate = statusMenu
            statusItem.button?.performClick(nil)
            assert(statusMenu.checked && chat.window.level == ChatWindow.pinnedLevel)
            print("PASS: status menu tracks above chat and restores pinned level.")
            NSStatusBar.system.removeStatusItem(statusItem)

            let attachmentPanel = NSOpenPanel()
            var sheetFinished = false
            attachmentPanel.beginSheetModal(for: chat.window) { _ in sheetFinished = true }
            try await wait { chat.window.attachedSheet != nil && attachmentPanel.isVisible }
            assert(attachmentPanel.level.rawValue >= chat.window.level.rawValue)
            appDelegate.hotKeyToggleChat()
            assert(!chat.isHiding && chat.window.isVisible, "Global shortcut hid an attachment sheet")
            chat.window.endSheet(attachmentPanel, returnCode: .cancel)
            try await wait { sheetFinished }
            print("PASS: attachment sheet stays above chat and blocks global hiding.")
            attachmentPanel.orderOut(nil)
            chat.window.orderOut(nil)
        }
        print("Window UI check passed: isolated preferences, bridge, appearance/accessibility, glass/fallback, geometry, Pin/nonactivation, image previews. No credentials or network used.")
    }

    static func checkSettings(_ defaults: UserDefaults) {
        assert(ChatUISettings(defaults: defaults) == ChatUISettings())
        let valid: [String: Any] = ["textScale": 1.25, "appearance": "dark", "sendWithCommand": true]
        let settings = ChatUISettings(message: valid)!
        settings.save(to: defaults)
        assert(ChatUISettings(defaults: defaults) == settings)
        let decoded = try! JSONSerialization.jsonObject(with: Data(settings.json.utf8))
        assert(ChatUISettings(message: decoded) == settings)
        for scale in [0.85, 2.0] {
            assert(ChatUISettings(message: valid.merging(["textScale": scale]) { _, new in new }) != nil)
        }
        let invalid: [[String: Any]] = [
            [:], ["textScale": 0.84], ["textScale": 2.01], ["textScale": Double.nan],
            ["textScale": Double.infinity], ["textScale": true], ["textScale": "1.25"],
            ["appearance": "Dark"], ["appearance": "dark');alert(1)//"], ["appearance": NSNull()],
            ["sendWithCommand": 1], ["sendWithCommand": "true"], ["sendWithCommand": NSNull()]
        ]
        assert(ChatUISettings(message: [:]) == nil && ChatUISettings(message: "invalid") == nil)
        for change in invalid where !change.isEmpty {
            assert(ChatUISettings(message: valid.merging(change) { _, new in new }) == nil)
        }
        defaults.set("large", forKey: "uiTextScale")
        defaults.set("sepia", forKey: "uiAppearance")
        // CFPreferences can treat numeric 1 as equal to an existing true and retain its type.
        defaults.removeObject(forKey: "uiSendWithCommand")
        defaults.set(1, forKey: "uiSendWithCommand")
        assert(ChatUISettings(defaults: defaults) == ChatUISettings(), "Corrupt preference result: \(ChatUISettings(defaults: defaults))")
        settings.save(to: defaults)
        assert(ChatUISettings(defaults: defaults) == settings)
    }

    static func checkFrames() {
        let screen = NSRect(x: 0, y: 40, width: 1440, height: 860)
        let second = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let centered = ChatWindow.restoredFrame(nil, visibleFrames: [screen])
        assert(centered.size == NSSize(width: 800, height: 720) && centered.midX == screen.midX && centered.midY == screen.midY)
        assert(ChatWindow.restoredFrame("garbage", visibleFrames: [screen]) == centered)
        for saved in [NSRect(x: 50, y: 90, width: 800, height: 620), NSRect(x: -1800, y: 80, width: 900, height: 800)] {
            assert(ChatWindow.restoredFrame(NSStringFromRect(saved), visibleFrames: [screen, second]) == saved)
        }
        for saved in [NSRect(x: 99000, y: -99000, width: 800, height: 720),
                      NSRect(x: -100, y: 800, width: 300, height: 200),
                      NSRect(x: 0, y: 0, width: 99999, height: 99999)] {
            let frame = ChatWindow.restoredFrame(NSStringFromRect(saved), visibleFrames: [screen])
            assert(screen.contains(frame) && frame.width >= 420 && frame.height >= 420)
        }
        let tiny = NSRect(x: 0, y: 0, width: 320, height: 300)
        let clamped = ChatWindow.restoredFrame(nil, visibleFrames: [tiny])
        assert(clamped.size == ChatWindow.minimumSize && clamped.maxY == tiny.maxY && clamped.minX == tiny.minX)
        assert(ChatWindow.restoredFrame(nil, visibleFrames: []).size == ChatWindow.defaultSize)
    }

    @MainActor static func checkShells() {
        let frame = NSRect(origin: .zero, size: ChatWindow.defaultSize)
        let content = NSView()
        let glass = ChatWindow.makeShell(content: content, frame: frame, reducedTransparency: false)
        #if compiler(>=6.2)
        #if canImport(AppKit, _underlyingVersion: 2685)
        if #available(macOS 26.0, *) {
            assert((glass as? NSGlassEffectView)?.contentView === content)
            assert((glass as? NSGlassEffectView)?.cornerRadius == 24)
        } else {
            assert(glass is NSVisualEffectView)
        }
        #else
        assert(glass is NSVisualEffectView)
        #endif
        #else
        assert(glass is NSVisualEffectView)
        #endif
        assert(content.frame.size == frame.size && content.autoresizingMask == [.width, .height])
        let solidContent = NSView()
        let solid = ChatWindow.makeShell(content: solidContent, frame: frame, reducedTransparency: true)
        assert(solid.subviews.contains(solidContent) && !(solid is NSVisualEffectView))
        assert(solid.layer?.cornerRadius == 24 && solid.layer?.masksToBounds == true)
    }

    static func imageFixture() throws -> ChatAttachment {
        let context = CGContext(data: nil, width: 2300, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.1, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2300, height: 600))
        let bytes = NSMutableData()
        let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        assert(CGImageDestinationFinalize(destination))
        return try AttachmentImporter.decode(bytes as Data, name: "Preview 'quoted' <image>.png")
    }

    @MainActor private static func checkJS(_ fixture: WindowFixture, _ expression: String) async throws {
        let result = try await fixture.view.evaluateJavaScript(expression)
        assert(result as? Bool == true, expression)
    }

    @MainActor static func wait(_ condition: () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if try await condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        fatalError("Window UI fixture timed out")
    }

    static func drain() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}
