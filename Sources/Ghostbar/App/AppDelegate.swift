import AppKit

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem?
    var chatWindow: ChatWindow?
    var globalHotKey: GlobalHotKey?
    private var statusMenuIsOpen = false
    private var menuRebuildPending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.title = "⬡"
        }
        buildMenu()
        addEditMenu()
        try? FileManager.default.createDirectory(
            atPath: NSHomeDirectory() + "/.ollama-chat",
            withIntermediateDirectories: true)
        globalHotKey = GlobalHotKey { [weak self] in self?.hotKeyToggleChat() }
        globalHotKey?.onAvailabilityChange = { [weak self] in
            self?.buildMenu()
            self?.chatWindow?.webView.sendGlobalShortcutStatus()
        }
        buildMenu()
        if CommandLine.arguments.contains("--debug-shortcut") {
            NSLog("Ghostbar shortcut startup native=%@ tap=%@", String(describing: globalHotKey?.nativeStatus), String(globalHotKey?.isActive == true))
        }
        if CommandLine.arguments.contains("--show-chat") { toggleChat() }
    }

    func applicationWillTerminate(_ notification: Notification) { globalHotKey?.stop() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if sender.modalWindow != nil { sender.abortModal() }
        return .terminateNow
    }

    var globalShortcutStatus: [String: String] {
        let key = (globalHotKey?.configuredShortcut ?? .toggle).displayString
        let mode: String
        let detail: String
        switch globalHotKey?.activeBackend ?? .stopped {
        case .suspended:
            mode = "Paused"
            detail = "Global shortcut is paused while Settings is open."
        case .eventTap:
            mode = "Event tap"
            detail = "Keyboard interception is enabled before ordinary application handling."
        case .native:
            mode = "Native"
            detail = "Native macOS hotkey registered. Enable Keyboard Tap in the menu for interception."
        case .resolving:
            mode = "Updating"
            detail = "Updating the shortcut for the current keyboard layout."
        case .local:
            mode = "Local only"
            detail = "Open Settings to change the shortcut, or enable Keyboard Tap in the menu."
        case .stopped:
            mode = "Inactive"
            detail = "Global shortcut handling is stopped."
        }
        return ["shortcut": key, "mode": mode, "detail": detail]
    }

    func hotKeyToggleChat() {
        if CommandLine.arguments.contains("--debug-shortcut") {
            NSLog("Ghostbar shortcut toggle visible=%@", String(chatWindow?.window.isVisible == true))
        }
        guard chatWindow?.window.attachedSheet == nil else { return }
        if chatWindow == nil { chatWindow = ChatWindow() }
        chatWindow?.setStatusMenuTracking(statusMenuIsOpen)
        if chatWindow?.window.isVisible == true && chatWindow?.isHiding == false {
            chatWindow?.hideWithoutActivating()
        } else {
            chatWindow?.showWithoutActivating()
        }
    }

    func addEditMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut",        action: #selector(NSText.cut(_:)),        keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy",       action: #selector(NSText.copy(_:)),       keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste",      action: #selector(NSText.paste(_:)),      keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)),  keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    func buildMenu() {
        guard !statusMenuIsOpen else { menuRebuildPending = true; return }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let openItem = NSMenuItem(title: "Open chat", action: #selector(toggleChat), keyEquivalent: "")
        openItem.target = self
        openItem.isEnabled = true
        menu.addItem(openItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(configureBackend), keyEquivalent: "")
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)
        if let hotKey = globalHotKey {
            let available = hotKey.isGlobalAvailable || hotKey.isSuspended
            let title = hotKey.isSuspended ? "Shortcut paused in Settings" : available
                ? "Show / Hide: \(hotKey.configuredShortcut.displayString) · \(globalShortcutStatus["mode"] ?? "")"
                : "Shortcut unavailable — change in Settings…"
            let shortcutStatus = NSMenuItem(title: title, action: available ? nil : #selector(configureBackend), keyEquivalent: "")
            shortcutStatus.target = self
            shortcutStatus.isEnabled = !available
            menu.addItem(shortcutStatus)
        }
        if globalHotKey?.isActive == false {
            let shortcutItem = NSMenuItem(title: "Enable Keyboard Tap…", action: #selector(enableGlobalShortcut), keyEquivalent: "")
            shortcutItem.target = self
            shortcutItem.isEnabled = true
            menu.addItem(shortcutItem)
        }
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)
        statusItem?.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        statusMenuIsOpen = true
        chatWindow?.setStatusMenuTracking(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusMenuIsOpen = false
        chatWindow?.setStatusMenuTracking(false)
        if menuRebuildPending {
            menuRebuildPending = false
            DispatchQueue.main.async { [weak self] in self?.buildMenu() }
        }
    }

    @objc func toggleChat() {
        if chatWindow == nil { chatWindow = ChatWindow() }
        chatWindow?.setStatusMenuTracking(statusMenuIsOpen)
        chatWindow?.showWithoutActivating()
    }

    @objc func configureBackend() {
        // Defer so the status menu finishes closing before the modal starts —
        // calling runModal inside a menu action handler corrupts AppKit's
        // menu-tracking state and leaves items grayed afterward.
        DispatchQueue.main.async { [weak self] in self?.showSettingsPanel() }
    }

    @objc private func enableGlobalShortcut() {
        globalHotKey?.start(requestAccess: true)
        if globalHotKey?.isActive == false,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showSettingsPanel() {
        globalHotKey?.isSuspended = true
        defer {
            globalHotKey?.isSuspended = false
            globalHotKey?.start()
        }
        NSApp.activate(ignoringOtherApps: true) // Settings is an explicit editing action.
        let cfg: BackendConfig
        do {
            cfg = try BackendConfig.load()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not load the saved API key"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
            return
        }

        let visibleFrame = (chatWindow?.window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pad: CGFloat = 24
        let panelW = min(600, visibleFrame.width - 32)

        let panel = SettingsPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelW, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Settings"
        panel.level = ChatWindow.settingsLevel
        panel.sharingType = .none
        switch UserDefaults.standard.string(forKey: "uiAppearance") {
        case "light": panel.appearance = NSAppearance(named: .aqua)
        case "dark": panel.appearance = NSAppearance(named: .darkAqua)
        default: panel.appearance = nil
        }
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        let titlebarHeight = panel.frame.height - panel.contentRect(forFrameRect: panel.frame).height
        let availableHeight = visibleFrame.height - titlebarHeight - 32
        panel.setContentSize(NSSize(width: panelW, height: min(720, availableHeight)))
        panel.contentMinSize = NSSize(width: min(480, panelW), height: min(420, availableHeight))
        panel.setFrameOrigin(NSPoint(x: visibleFrame.midX - panel.frame.width / 2,
                                     y: visibleFrame.midY - panel.frame.height / 2))

        struct Preset {
            let label: String
            let type:  BackendType
            let url:   String
            let hint:  String
        }
        let presets: [Preset] = [
            Preset(label: "Ollama",        type: .ollama,     url: "http://localhost:11434",              hint: "Local Ollama instance"),
            Preset(label: "OpenAI",        type: .openai,     url: "https://api.openai.com/v1",           hint: "Requires API key"),
            Preset(label: "Anthropic",     type: .anthropic,  url: "https://api.anthropic.com/v1",        hint: "Requires API key"),
            Preset(label: "OpenRouter",    type: .openrouter, url: "https://openrouter.ai/api/v1",        hint: "Requires API key"),
            Preset(label: "NVIDIA NIM",    type: .openai,     url: "https://integrate.api.nvidia.com/v1", hint: "Requires API key"),
            Preset(label: "llama.cpp",     type: .openai,     url: "http://localhost:8080/v1",            hint: "Local llama.cpp server"),
            Preset(label: "LM Studio",     type: .openai,     url: "http://localhost:1234/v1",            hint: "Local LM Studio server"),
            Preset(label: "vLLM",          type: .openai,     url: "http://localhost:8000/v1",            hint: "Local vLLM server"),
        ]

        let selectedIdx = presets.firstIndex(where: { $0.url == cfg.url && $0.type == cfg.type })
                       ?? presets.firstIndex(where: { $0.type == cfg.type })
                       ?? 0

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment   = .leading
        stack.spacing     = 12
        stack.detachesHiddenViews = false

        func addFormView(_ view: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        func addSection(_ title: String, separated: Bool = true) {
            if separated {
                let separator = NSBox()
                separator.boxType = .separator
                addFormView(separator)
                if let previous = stack.arrangedSubviews.dropLast().last {
                    stack.setCustomSpacing(24, after: previous)
                }
                stack.setCustomSpacing(20, after: separator)
            }
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 15, weight: .semibold)
            label.textColor = .labelColor
            addFormView(label)
            stack.setCustomSpacing(16, after: label)
        }

        func formRow(_ title: String, controls: [NSView]) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .labelColor
            label.widthAnchor.constraint(equalToConstant: 96).isActive = true
            let row = NSStackView(views: [label] + controls)
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 12
            row.detachesHiddenViews = false
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor).isActive = true
            controls.last?.trailingAnchor.constraint(equalTo: row.trailingAnchor).isActive = true
            for view in controls {
                view.setContentHuggingPriority(.defaultLow, for: .horizontal)
                view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                if let control = view as? NSControl {
                    control.font = .systemFont(ofSize: 14)
                    control.controlSize = .large
                    control.setAccessibilityLabel(title)
                    control.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
                }
                if let field = view as? NSTextField {
                    field.textColor = .textColor
                    field.backgroundColor = .textBackgroundColor
                }
            }
            return row
        }

        func helpText(_ text: String) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 13)
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            return label
        }

        let backendPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        backendPopup.addItems(withTitles: presets.map(\.label))
        backendPopup.selectItem(at: selectedIdx)
        let backendRow = formRow("Backend", controls: [backendPopup])

        let urlField = NSTextField()
        urlField.stringValue = cfg.url
        urlField.placeholderString = "http://localhost:11434"
        let urlRow = formRow("URL", controls: [urlField])

        let hint = helpText(presets[selectedIdx].hint)

        class BackendPopupHandler: NSObject {
            weak var urlField: NSTextField?
            weak var hintField: NSTextField?
            weak var backendPopup: NSPopUpButton?
            var presets: [Preset] = []
            @objc func handle() {
                let idx = backendPopup?.indexOfSelectedItem ?? 0
                guard idx < presets.count else { return }
                let p = presets[idx]
                if !p.url.isEmpty { urlField?.stringValue = p.url }
                hintField?.stringValue = p.hint
            }
        }
        let bpHandler = BackendPopupHandler()
        bpHandler.urlField     = urlField
        bpHandler.hintField    = hint
        bpHandler.backendPopup = backendPopup
        bpHandler.presets      = presets
        objc_setAssociatedObject(backendPopup, "bpHandler", bpHandler, .OBJC_ASSOCIATION_RETAIN)
        backendPopup.target = bpHandler
        backendPopup.action = #selector(BackendPopupHandler.handle)

        let keyField = NSSecureTextField()
        keyField.stringValue = cfg.apiKey
        keyField.placeholderString = "Optional"
        let keyRow = formRow("API key", controls: [keyField])

        class BackendTestHandler: NSObject {
            weak var urlField: NSTextField?
            weak var keyField: NSSecureTextField?
            weak var backendPopup: NSPopUpButton?
            weak var statusLbl: NSTextField?
            weak var refreshBtn: NSButton?
            var modelPicker: PrivateDropdown?
            var presets: [Preset] = []
            var refreshID = UUID()

            var currentType: BackendType {
                let idx = backendPopup?.indexOfSelectedItem ?? 0
                return idx < presets.count ? presets[idx].type : .ollama
            }

            @objc func test() {
                guard let url = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                      let status = statusLbl else { return }
                let isOllama = currentType == .ollama
                let apiKey   = keyField?.stringValue ?? ""
                status.textColor   = .secondaryLabelColor
                status.stringValue = "Testing…"
                let endpoint = isOllama ? "\(url)/api/tags" : "\(url)/models"
                guard let reqURL = URL(string: endpoint) else {
                    status.stringValue = "✗ Invalid URL"; status.textColor = .systemRed; return
                }
                var req = URLRequest(url: reqURL, timeoutInterval: 5)
                if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
                URLSession.shared.dataTask(with: req) { _, response, error in
                    RunLoop.main.perform(inModes: [.common]) {
                        if let e = error {
                            status.stringValue = "✗ \(e.localizedDescription)"; status.textColor = .systemRed
                        } else if let http = response as? HTTPURLResponse, http.statusCode < 300 {
                            status.stringValue = "✓ Connected"; status.textColor = .systemGreen
                        } else {
                            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                            status.stringValue = "✗ HTTP \(code)"; status.textColor = .systemRed
                        }
                    }
                }.resume()
            }

            @objc func refresh() {
                guard let url = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                      let picker = modelPicker else { return }
                let backend  = currentType
                let isOllama = backend == .ollama
                let apiKey   = keyField?.stringValue ?? ""
                let requestID = UUID()
                refreshID = requestID
                refreshBtn?.isEnabled = false
                picker.emptyMessage = "Loading models…"
                picker.items = []
                let endpoint = isOllama ? "\(url)/api/tags" : "\(url)/models"
                guard let reqURL = URL(string: endpoint) else {
                    picker.emptyMessage = "Invalid URL"
                    refreshBtn?.isEnabled = true
                    return
                }
                var req = URLRequest(url: reqURL, timeoutInterval: 5)
                if backend == .anthropic {
                    if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                } else if !apiKey.isEmpty {
                    req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                }
                URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
                    var names: [String] = []
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if let data = data, (200..<300).contains(status) {
                        if isOllama {
                            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let models = json["models"] as? [[String: Any]] {
                                names = models.compactMap { $0["name"] as? String }
                            }
                        } else {
                            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let models = json["data"] as? [[String: Any]] {
                                names = models.compactMap { $0["id"] as? String }.sorted()
                            }
                        }
                    }
                    RunLoop.main.perform(inModes: [.common]) { [weak self] in
                        guard let self, self.refreshID == requestID else { return }
                        self.refreshBtn?.isEnabled = true
                        guard self.currentType == backend,
                              self.urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == url,
                              self.keyField?.stringValue == apiKey else {
                            picker.emptyMessage = "Provider changed — refresh models."
                            picker.items = []
                            return
                        }
                        picker.emptyMessage = error != nil ? "Could not load models. Try Refresh." :
                            !(200..<300).contains(status) ? "Could not load models (HTTP \(status))." : "No models found"
                        picker.items = Array(Set(names.filter { !$0.isEmpty && $0.utf8.count <= 1024 })).sorted()
                        if picker.selected.isEmpty, let first = picker.items.first { picker.selected = first }
                    }
                }.resume()
            }
        }

        let testRow = NSStackView()
        testRow.orientation = .horizontal
        testRow.alignment = .centerY
        testRow.spacing = 12
        let testBtn = NSButton(title: "Test Connection", target: nil, action: nil)
        testBtn.bezelStyle = .rounded
        testBtn.font = .systemFont(ofSize: 14)
        testBtn.controlSize = .large
        testBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        let statusLbl = helpText("")
        testRow.addArrangedSubview(testBtn)
        testRow.addArrangedSubview(statusLbl)

        let modelPicker = PrivateDropdown()
        modelPicker.selected = UserDefaults.standard.string(forKey: "selectedModel") ?? ""
        let refreshBtn = NSButton(title: "", target: nil, action: nil)
        refreshBtn.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh models")
        refreshBtn.bezelStyle = .rounded
        refreshBtn.toolTip = "Refresh models"
        let modelsRow = formRow("Model", controls: [modelPicker.button, refreshBtn])
        refreshBtn.setAccessibilityLabel("Refresh models")
        refreshBtn.widthAnchor.constraint(equalToConstant: 36).isActive = true
        objc_setAssociatedObject(stack, "modelPicker", modelPicker, .OBJC_ASSOCIATION_RETAIN)

        let testHandler = BackendTestHandler()
        testHandler.urlField     = urlField
        testHandler.keyField     = keyField
        testHandler.backendPopup = backendPopup
        testHandler.statusLbl    = statusLbl
        testHandler.modelPicker  = modelPicker
        testHandler.refreshBtn   = refreshBtn
        testHandler.presets      = presets
        objc_setAssociatedObject(stack, "testHandler", testHandler, .OBJC_ASSOCIATION_RETAIN)
        testBtn.target    = testHandler
        testBtn.action    = #selector(BackendTestHandler.test)
        refreshBtn.target = testHandler
        refreshBtn.action = #selector(BackendTestHandler.refresh)
        testHandler.refresh()

        let recorder = ShortcutRecorder(storagePrefix: "shortcut", defaultShortcut: .default)
        recorder.onChange = { [weak self] _ in self?.chatWindow?.webView.sendShortcut() }
        let shortcutRow = formRow("Microphone", controls: [recorder.field])
        let shortcutHint = helpText("Click to record. Return confirms a modifier-only shortcut; Escape cancels.")
        objc_setAssociatedObject(stack, "recorder", recorder, .OBJC_ASSOCIATION_RETAIN)

        let toggleRecorder = ShortcutRecorder(storagePrefix: "toggleShortcut", defaultShortcut: .defaultToggle, requiresKey: true)
        toggleRecorder.onChange = { [weak self] s in self?.globalHotKey?.register(s) }
        let toggleRow = formRow("Show / Hide", controls: [toggleRecorder.field])
        let toggleHint = helpText("Default: \(RecordingShortcut.defaultToggle.displayString). Native global hotkey; Accessibility is optional. A key is required; Escape cancels.")
        objc_setAssociatedObject(stack, "toggleRecorder", toggleRecorder, .OBJC_ASSOCIATION_RETAIN)

        let captureRecorder = ShortcutRecorder(storagePrefix: "captureShortcut", defaultShortcut: .defaultCapture)
        captureRecorder.onChange = { [weak self] _ in self?.chatWindow?.webView.sendCaptureShortcut() }
        let captureRow = formRow("Screenshot", controls: [captureRecorder.field])
        let captureHint = helpText("Capture a screenshot. Click to record; Escape cancels.")
        objc_setAssociatedObject(stack, "captureRecorder", captureRecorder, .OBJC_ASSOCIATION_RETAIN)

        let sysLabel = NSTextField(labelWithString: "System prompt")
        sysLabel.font = .systemFont(ofSize: 13, weight: .medium)
        let sysTextView = NSTextView()
        sysTextView.isEditable = true
        sysTextView.isRichText = false
        sysTextView.font = .systemFont(ofSize: 14)
        sysTextView.string = UserDefaults.standard.string(forKey: "systemPrompt") ?? ""
        sysTextView.textContainerInset = NSSize(width: 10, height: 10)
        sysTextView.backgroundColor = .textBackgroundColor
        sysTextView.textColor = .textColor
        sysTextView.setAccessibilityLabel("System prompt")
        let sysScroll = NSScrollView()
        sysScroll.documentView = sysTextView
        sysScroll.hasVerticalScroller = true
        sysScroll.autohidesScrollers = true
        sysScroll.borderType = .bezelBorder
        sysScroll.heightAnchor.constraint(equalToConstant: 112).isActive = true

        let sysRow = NSStackView()
        sysRow.orientation = .vertical
        sysRow.alignment = .leading
        sysRow.spacing = 8
        sysRow.addArrangedSubview(sysLabel)
        sysRow.addArrangedSubview(sysScroll)
        sysScroll.widthAnchor.constraint(equalTo: sysRow.widthAnchor).isActive = true

        let shotDefaultText = "Look at this screenshot. Find any programming problem, error, or bug and explain how to fix it."
        let shotLabel = NSTextField(labelWithString: "Screenshot prompt")
        shotLabel.font = .systemFont(ofSize: 13, weight: .medium)
        let shotDefaultBtn = NSButton(title: "Default", target: nil, action: nil)
        shotDefaultBtn.bezelStyle = .rounded
        shotDefaultBtn.font = .systemFont(ofSize: 13)
        shotDefaultBtn.toolTip = "Restore the default screenshot prompt"
        let shotLabelRow = NSStackView()
        shotLabelRow.orientation = .horizontal
        shotLabelRow.alignment = .centerY
        shotLabelRow.spacing = 8
        shotLabelRow.addArrangedSubview(shotLabel)
        shotLabelRow.addArrangedSubview(NSView())
        shotLabelRow.addArrangedSubview(shotDefaultBtn)

        let shotTextView = NSTextView()
        shotTextView.isEditable = true
        shotTextView.isRichText = false
        shotTextView.font = .systemFont(ofSize: 14)
        shotTextView.string = UserDefaults.standard.string(forKey: "screenshotPrompt") ?? ""
        shotTextView.textContainerInset = NSSize(width: 10, height: 10)
        shotTextView.backgroundColor = .textBackgroundColor
        shotTextView.textColor = .textColor
        shotTextView.setAccessibilityLabel("Screenshot prompt")
        let shotScroll = NSScrollView()
        shotScroll.documentView = shotTextView
        shotScroll.hasVerticalScroller = true
        shotScroll.autohidesScrollers = true
        shotScroll.borderType = .bezelBorder
        shotScroll.heightAnchor.constraint(equalToConstant: 112).isActive = true

        for textView in [sysTextView, shotTextView] {
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            textView.minSize = .zero
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: panelW - 2 * pad, height: .greatestFiniteMagnitude)
        }

        class DefaultBtnHandler: NSObject {
            weak var textView: NSTextView?
            var defaultText = ""
            @objc func setDefault() { textView?.string = defaultText }
        }
        let shotDefaultHandler = DefaultBtnHandler()
        shotDefaultHandler.textView = shotTextView
        shotDefaultHandler.defaultText = shotDefaultText
        objc_setAssociatedObject(stack, "shotDefaultHandler", shotDefaultHandler, .OBJC_ASSOCIATION_RETAIN)
        shotDefaultBtn.target = shotDefaultHandler
        shotDefaultBtn.action = #selector(DefaultBtnHandler.setDefault)

        let shotRow = NSStackView()
        shotRow.orientation = .vertical
        shotRow.alignment = .leading
        shotRow.spacing = 8
        shotRow.addArrangedSubview(shotLabelRow)
        shotRow.addArrangedSubview(shotScroll)
        shotLabelRow.widthAnchor.constraint(equalTo: shotRow.widthAnchor).isActive = true
        shotScroll.widthAnchor.constraint(equalTo: shotRow.widthAnchor).isActive = true

        addSection("Connection", separated: false)
        for view in [backendRow, urlRow, hint, keyRow, testRow, modelsRow] { addFormView(view) }
        addSection("Shortcuts")
        for view in [shortcutRow, shortcutHint, captureRow, captureHint, toggleRow, toggleHint] { addFormView(view) }
        for row in [shortcutRow, captureRow, toggleRow] { stack.setCustomSpacing(4, after: row) }
        addSection("Prompts")
        addFormView(sysRow)
        addFormView(shotRow)

        var saved = false
        let saveBtn   = NSButton(title: "Save",   target: nil, action: nil)
        let cancelBtn = NSButton(title: "Cancel", target: nil, action: nil)
        saveBtn.bezelStyle   = .rounded
        cancelBtn.bezelStyle = .rounded
        for button in [saveBtn, cancelBtn] {
            button.font = .systemFont(ofSize: 14, weight: .medium)
            button.controlSize = .large
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 88).isActive = true
        }
        saveBtn.bezelColor = NSColor(srgbRed: 0.10, green: 0.48, blue: 0.37, alpha: 1)
        saveBtn.keyEquivalent   = "\r"
        cancelBtn.keyEquivalent = "\u{1b}"

        class BtnHandler: NSObject {
            var onSave: (() -> Void)?
            var onCancel: (() -> Void)?
            @objc func save()   { onSave?()   }
            @objc func cancel() { onCancel?() }
        }
        let btnHandler = BtnHandler()
        btnHandler.onSave = {
            let idx = backendPopup.indexOfSelectedItem
            let preset = idx < presets.count ? presets[idx] : presets[0]
            var newCfg = BackendConfig(
                type: preset.type,
                url: urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                apiKey: keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if newCfg.url.isEmpty { newCfg.url = preset.url }
            do {
                try BackendConfig.save(newCfg)
                saved = true
                NSApp.stopModal()
            } catch {
                // Keep the form and entered key available for retry.
                let alert = NSAlert()
                alert.messageText = "Settings were not saved"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.beginSheetModal(for: panel)
            }
        }
        btnHandler.onCancel = { saved = false; NSApp.stopModal() }
        saveBtn.target   = btnHandler; saveBtn.action   = #selector(BtnHandler.save)
        cancelBtn.target = btnHandler; cancelBtn.action = #selector(BtnHandler.cancel)

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 12
        btnRow.addArrangedSubview(NSView())
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(saveBtn)

        let content = NSView(frame: NSRect(origin: .zero, size: panel.contentRect(forFrameRect: panel.frame).size))
        panel.contentView = ChatWindow.makeShell(content: content, frame: content.bounds,
            reducedTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        let heading = NSTextField(labelWithString: "Make Ghostbar yours")
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        heading.textColor = .labelColor
        let subtitle = helpText("Connection, keyboard shortcuts, and instructions for your assistant.")
        let header = NSStackView(views: [heading, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 6
        subtitle.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true

        let formScroll = NSScrollView()
        formScroll.drawsBackground = false
        formScroll.hasVerticalScroller = true
        formScroll.autohidesScrollers = true
        formScroll.horizontalScrollElasticity = .none
        // A flipped document opens at Connection, even when the form exceeds the screen.
        class SettingsDocument: NSView {
            override var isFlipped: Bool { true }
        }
        let document = SettingsDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        formScroll.documentView = document
        document.addSubview(stack)
        let footerRule = NSBox()
        footerRule.boxType = .separator
        for view in [header, formScroll, footerRule, btnRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            formScroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 20),
            formScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            formScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            formScroll.bottomAnchor.constraint(equalTo: footerRule.topAnchor, constant: -8),
            document.topAnchor.constraint(equalTo: formScroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: formScroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: formScroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -pad),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            footerRule.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            footerRule.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            btnRow.topAnchor.constraint(equalTo: footerRule.bottomAnchor, constant: 12),
            btnRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            btnRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            btnRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        // Keep the footer in the key loop regardless of scroll position.
        let keyViews: [NSView] = [backendPopup, urlField, keyField, testBtn, modelPicker.button,
                                  refreshBtn, sysTextView, shotDefaultBtn, shotTextView, cancelBtn, saveBtn]
        panel.autorecalculatesKeyViewLoop = false
        for (index, view) in keyViews.enumerated() {
            view.nextKeyView = keyViews[(index + 1) % keyViews.count]
        }

        objc_setAssociatedObject(panel, "btnHandler", btnHandler, .OBJC_ASSOCIATION_RETAIN)
        panel.initialFirstResponder = urlField

        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        modelPicker.close()
        NSApp.activate(ignoringOtherApps: true)

        if saved {
            if !modelPicker.selected.isEmpty {
                UserDefaults.standard.set(modelPicker.selected, forKey: "selectedModel")
            }
            let sysPrompt = sysTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(sysPrompt.isEmpty ? nil : sysPrompt, forKey: "systemPrompt")
            let shotPrompt = shotTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(shotPrompt.isEmpty ? nil : shotPrompt, forKey: "screenshotPrompt")
            chatWindow?.webView.sendScreenshotPrompt()
            chatWindow?.webView.sendSavedModel()
            chatWindow?.webView.fetchModels()
        }
    }

    @objc func quit() { NSApp.terminate(nil) }
}
