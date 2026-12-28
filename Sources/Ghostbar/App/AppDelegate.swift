import AppKit
import AVFoundation

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem?
    var chatWindow: ChatWindow?
    var globalHotKey: GlobalHotKey?
    private let appUpdater = AppUpdater()
    @MainActor private lazy var voice = VoiceAssistant()
    @MainActor private lazy var desktopVoice = DesktopVoice()
    @MainActor private lazy var notchUX = NotchUXController()
    private var statusMenuIsOpen = false
    private var menuRebuildPending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        appUpdater.onStateChange = { [weak self] in self?.refreshUpdatePresentation() }
        appUpdater.start()
        voice.start()
        desktopVoice.chatIsRecording = { [weak self] in self?.chatWindow?.webView.isRecording == true }
        desktopVoice.openChat = { [weak self] in self?.toggleChat() }
        desktopVoice.notchUX = notchUX
        desktopVoice.start()
        notchUX.openChat = { [weak self] in self?.toggleChat() }
        notchUX.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshStatusItemBadge()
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
        PermissionsGate.shared.onStatusChange = { [weak self] in self?.buildMenu() }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { PermissionsGate.shared.showIfNeededOnLaunch() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        voice.stop()
        desktopVoice.stop()
        notchUX.stop()
        globalHotKey?.stop()
        chatWindow?.webView.cancelResponse()
        OpenCodeProcess.cancelAll()
    }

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
        ensureChatWindow()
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
        appMenu.autoenablesItems = false
        addUpdateMenuItems(to: appMenu)
        syncInstallReadyMenuItem(in: appMenu, pinToTop: true)
        appMenu.addItem(.separator())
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

    @MainActor @objc private func configureVoice() { voice.configure() }
    @MainActor @objc private func startDictation() { desktopVoice.beginDictation() }
    @MainActor @objc private func startVoiceAction() { desktopVoice.beginAction() }
    @MainActor @objc private func toggleTaskList() { notchUX.toggleTasks() }
    @MainActor @objc private func setupRequiredPermissions() { PermissionsGate.shared.show() }

    func buildMenu() {
        guard !statusMenuIsOpen else { menuRebuildPending = true; return }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        syncInstallReadyMenuItem(in: menu, pinToTop: true)
        let openItem = NSMenuItem(title: "Open chat", action: #selector(toggleChat), keyEquivalent: "")
        openItem.target = self
        openItem.isEnabled = true
        menu.addItem(openItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(configureBackend), keyEquivalent: "")
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)
        let permissionsReady = MainActor.assumeIsolated { PermissionsGate.shared.snapshot().isReady }
        if !permissionsReady {
            let permissionsItem = NSMenuItem(title: "Setup Required Permissions…", action: #selector(setupRequiredPermissions), keyEquivalent: "")
            permissionsItem.target = self
            permissionsItem.isEnabled = true
            permissionsItem.identifier = NSUserInterfaceItemIdentifier("setupRequiredPermissions")
            menu.addItem(permissionsItem)
        }
        let voiceItem = NSMenuItem(title: "Voice Assistant…", action: #selector(configureVoice), keyEquivalent: "")
        voiceItem.target = self
        voiceItem.isEnabled = true
        menu.addItem(voiceItem)
        let dictationItem = NSMenuItem(title: "Start Dictation", action: #selector(startDictation), keyEquivalent: "")
        dictationItem.target = self
        dictationItem.isEnabled = true
        menu.addItem(dictationItem)
        let actionItem = NSMenuItem(title: "Voice to Action", action: #selector(startVoiceAction), keyEquivalent: "")
        actionItem.target = self
        actionItem.isEnabled = true
        menu.addItem(actionItem)
        let tasksItem = NSMenuItem(title: "Task List", action: #selector(toggleTaskList), keyEquivalent: "")
        tasksItem.target = self
        tasksItem.isEnabled = true
        menu.addItem(tasksItem)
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
        addUpdateMenuItems(to: menu)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)
        statusItem?.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshUpdatePresentation()
        refreshPermissionsMenuItem(in: menu)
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
        ensureChatWindow()
        chatWindow?.setStatusMenuTracking(statusMenuIsOpen)
        chatWindow?.showWithoutActivating()
    }

    private func ensureChatWindow() {
        if chatWindow == nil { chatWindow = ChatWindow() }
        chatWindow?.webView.onSpatialQuery = { [weak self] query in
            guard let self else { return "Ghostbar could not highlight that control." }
            return await self.highlightFromChat(query)
        }
    }

    @MainActor
    private func highlightFromChat(_ query: String) async -> String {
        await notchUX.highlight(query: query)
    }

    private func addUpdateMenuItems(to menu: NSMenu) {
        let check = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        check.identifier = NSUserInterfaceItemIdentifier("checkForUpdates")
        menu.addItem(check)
        let automatic = NSMenuItem(title: "Automatically Update", action: #selector(toggleAutomaticUpdates), keyEquivalent: "")
        automatic.target = self
        automatic.identifier = NSUserInterfaceItemIdentifier("automaticUpdates")
        menu.addItem(automatic)
        refreshUpdateMenuItems(in: menu)
    }

    private func refreshPermissionsMenuItem(in menu: NSMenu) {
        let ready = MainActor.assumeIsolated { PermissionsGate.shared.snapshot().isReady }
        let itemID = NSUserInterfaceItemIdentifier("setupRequiredPermissions")
        if let existing = menu.items.first(where: { $0.identifier == itemID }) {
            if ready, let index = menu.items.firstIndex(of: existing) {
                menu.removeItem(at: index)
            }
            return
        }
        guard !ready, let settingsIndex = menu.items.firstIndex(where: { $0.title == "Settings…" }) else { return }
        let permissionsItem = NSMenuItem(title: "Setup Required Permissions…", action: #selector(setupRequiredPermissions), keyEquivalent: "")
        permissionsItem.target = self
        permissionsItem.isEnabled = true
        permissionsItem.identifier = itemID
        menu.insertItem(permissionsItem, at: settingsIndex + 1)
    }

    private func refreshUpdatePresentation() {
        refreshStatusItemBadge()
        refreshUpdateMenuItems()
    }

    private func refreshStatusItemBadge() {
        guard let button = statusItem?.button else { return }
        if appUpdater.hasReadyUpdate {
            button.title = "⬡●"
            button.toolTip = appUpdater.installAndRelaunchMenuTitle
        } else {
            button.title = "⬡"
            button.toolTip = nil
        }
    }

    private func refreshUpdateMenuItems() {
        if let menu = statusItem?.menu {
            syncInstallReadyMenuItem(in: menu, pinToTop: true)
            refreshUpdateMenuItems(in: menu)
        }
        if let menu = NSApp.mainMenu?.items.first?.submenu {
            syncInstallReadyMenuItem(in: menu, pinToTop: true)
            refreshUpdateMenuItems(in: menu)
        }
    }

    private func syncInstallReadyMenuItem(in menu: NSMenu, pinToTop: Bool) {
        let itemID = NSUserInterfaceItemIdentifier("installReadyUpdate")
        let separatorID = NSUserInterfaceItemIdentifier("installReadyUpdateSeparator")
        if let existing = menu.items.first(where: { $0.identifier == itemID }) {
            if let title = appUpdater.installAndRelaunchMenuTitle {
                existing.title = title
                existing.isEnabled = true
                existing.toolTip = "Install the downloaded update and relaunch Ghostbar Superbuffed."
                return
            }
            if let index = menu.items.firstIndex(of: existing) {
                menu.removeItem(at: index)
                if index < menu.numberOfItems, menu.item(at: index)?.identifier == separatorID {
                    menu.removeItem(at: index)
                }
            }
            return
        }
        guard pinToTop, let title = appUpdater.installAndRelaunchMenuTitle else { return }
        let item = NSMenuItem(title: title, action: #selector(installReadyUpdate), keyEquivalent: "")
        item.target = self
        item.identifier = itemID
        item.isEnabled = true
        item.toolTip = "Install the downloaded update and relaunch Ghostbar Superbuffed."
        menu.insertItem(item, at: 0)
        let separator = NSMenuItem.separator()
        separator.identifier = separatorID
        menu.insertItem(separator, at: 1)
    }

    private func refreshUpdateMenuItems(in menu: NSMenu) {
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "installReadyUpdate":
                if let title = appUpdater.installAndRelaunchMenuTitle {
                    item.title = title
                    item.isEnabled = true
                }
            case "checkForUpdates":
                item.title = appUpdater.hasUpdateReminder ? "Check for Updates… — Update Available" : "Check for Updates…"
                item.isEnabled = appUpdater.canCheckForUpdates
                item.toolTip = appUpdater.isAvailable ? "Check for a new version of Ghostbar Superbuffed." : appUpdater.unavailabilityReason
            case "automaticUpdates":
                item.isEnabled = appUpdater.isAvailable
                item.state = appUpdater.automaticallyChecksForUpdates
                    ? (appUpdater.automaticallyDownloadsUpdates ? .on : .mixed) : .off
                item.toolTip = appUpdater.isAvailable
                    ? "Check and download automatically. A downloaded update can be installed from the menu or when you quit; your chat is not interrupted."
                    : appUpdater.unavailabilityReason
            default: break
            }
        }
    }

    @objc private func checkForUpdates() {
        // Let AppKit finish menu tracking before Sparkle presents its update UI.
        DispatchQueue.main.async { [weak self] in self?.appUpdater.checkForUpdates() }
    }

    @objc private func installReadyUpdate() {
        // Let AppKit finish menu tracking before Sparkle relaunches the app.
        DispatchQueue.main.async { [weak self] in self?.appUpdater.installReadyUpdate() }
    }

    @objc private func toggleAutomaticUpdates() {
        appUpdater.setAutomaticUpdatesEnabled(!(appUpdater.automaticallyChecksForUpdates && appUpdater.automaticallyDownloadsUpdates))
    }

    @objc func configureBackend() {
        // Defer so the status menu finishes closing before the modal starts —
        // calling runModal inside a menu action handler corrupts AppKit's
        // menu-tracking state and leaves items grayed afterward.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.showSettingsPanel() }
        }
    }

    @objc private func enableGlobalShortcut() {
        globalHotKey?.start(requestAccess: true)
        if globalHotKey?.isActive == false,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor private func showSettingsPanel() {
        globalHotKey?.isSuspended = true
        desktopVoice.setSuspended(true)
        defer {
            desktopVoice.setSuspended(false)
            desktopVoice.reload()
            notchUX.reload()
            globalHotKey?.isSuspended = false
            globalHotKey?.start()
            buildMenu()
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

        let sourcePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        sourcePopup.addItems(withTitles: ["OpenCode", "Custom"])
        sourcePopup.selectItem(at: cfg.source == .openCode ? 0 : 1)
        let sourceRow = formRow("Providers", controls: [sourcePopup])
        let sourceHint = helpText("OpenCode uses all its connected models and existing sign-ins. Custom accepts your own endpoint, API type, key, and model ID.")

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
            var changed: (() -> Void)?
            @objc func handle() {
                let idx = backendPopup?.indexOfSelectedItem ?? 0
                guard idx < presets.count else { return }
                let p = presets[idx]
                if !p.url.isEmpty { urlField?.stringValue = p.url }
                hintField?.stringValue = p.hint
                changed?()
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
        let manualModelField = NSTextField()
        manualModelField.stringValue = cfg.manualModel
        manualModelField.placeholderString = "Optional — use when /models is unavailable"
        let manualModelRow = formRow("Model ID", controls: [manualModelField])
        let openCodeModelField = NSTextField()
        openCodeModelField.stringValue = UserDefaults.standard.string(forKey: "openCodeModelOverride") ?? ""
        openCodeModelField.placeholderString = "Optional — provider/model#variant"
        let openCodeModelRow = formRow("Exact model", controls: [openCodeModelField])

        // UI state is only accessed on the main run loop. Detached discovery carries a weak
        // reference back to that loop; it must not queue behind the modal's main-queue block.
        class BackendTestHandler: NSObject, @unchecked Sendable {
            weak var urlField: NSTextField?
            weak var keyField: NSSecureTextField?
            weak var backendPopup: NSPopUpButton?
            weak var statusLbl: NSTextField?
            weak var refreshBtn: NSButton?
            weak var sourcePopup: NSPopUpButton?
            weak var manualModelField: NSTextField?
            var credentialDraft: BackendCredentialDraft?
            var modelPicker: PrivateDropdown?
            var presets: [Preset] = []
            var refreshID = UUID()
            var openCodeTask: Task<Void, Never>?
            var networkTask: URLSessionDataTask?
            var isOpenCode: Bool { sourcePopup?.indexOfSelectedItem == 0 }

            var currentType: BackendType {
                let idx = backendPopup?.indexOfSelectedItem ?? 0
                return idx < presets.count ? presets[idx].type : .ollama
            }

            func invalidateRequests() {
                refreshID = UUID()
                networkTask?.cancel()
                networkTask = nil
                openCodeTask?.cancel()
                refreshBtn?.isEnabled = true
            }

            func providerChanged() {
                guard credentialDraft?.changeProvider(type: currentType, url: urlField?.stringValue ?? "") == true else { return }
                // Clear before any request can observe a new endpoint paired with the old key.
                keyField?.stringValue = ""
                manualModelField?.stringValue = ""
                invalidateRequests()
                modelPicker?.items = []
                modelPicker?.selected = ""
                modelPicker?.emptyMessage = "Provider changed — enter its key, then Refresh."
                statusLbl?.stringValue = "Provider changed. Enter its API key if required, then Refresh."
                statusLbl?.textColor = .secondaryLabelColor
            }

            func resolveKey() throws -> String {
                providerChanged() // Also protect requests/save if URL editing has not ended yet.
                guard let credentialDraft else { throw OpenCodeError("The provider settings are unavailable.") }
                let key = try credentialDraft.resolveKey(entered: keyField?.stringValue ?? "") {
                    try BackendConfig.storage.loadCustom().apiKey
                }
                keyField?.stringValue = key
                return key
            }

            @objc func test() {
                if isOpenCode { refresh(); return }
                guard let url = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                      let status = statusLbl else { return }
                let isOllama = currentType == .ollama
                let apiKey: String
                do { apiKey = try resolveKey() }
                catch { status.stringValue = error.localizedDescription; status.textColor = .systemRed; return }
                invalidateRequests()
                let requestID = refreshID
                let hasManualModel = !(manualModelField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
                status.textColor   = .secondaryLabelColor
                status.stringValue = "Testing…"
                let endpoint = isOllama ? "\(url)/api/tags" : "\(url)/models"
                guard let reqURL = URL(string: endpoint) else {
                    status.stringValue = "✗ Invalid URL"; status.textColor = .systemRed; return
                }
                var req = URLRequest(url: reqURL, timeoutInterval: 5)
                if currentType == .anthropic {
                    req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                } else if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
                networkTask = URLSession.shared.dataTask(with: req) { [weak self] _, response, error in
                    RunLoop.main.perform(inModes: [.common]) { [weak self] in
                        guard let self, self.refreshID == requestID, !self.isOpenCode else { return }
                        if let e = error {
                            status.stringValue = "✗ \(e.localizedDescription)"; status.textColor = .systemRed
                        } else if let http = response as? HTTPURLResponse, http.statusCode < 300 {
                            status.stringValue = "✓ Connected"; status.textColor = .systemGreen
                        } else {
                            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                            if hasManualModel && [404, 405, 501].contains(code) {
                                status.stringValue = "Model discovery unsupported (HTTP \(code)). Your manual model ID can still be used; inference was not tested."
                                status.textColor = .secondaryLabelColor
                            } else {
                                status.stringValue = "✗ HTTP \(code)"; status.textColor = .systemRed
                            }
                        }
                    }
                }
                networkTask?.resume()
            }

            @objc func refresh() {
                guard let url = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                      let picker = modelPicker else { return }
                let backend  = currentType
                let isOllama = backend == .ollama
                let apiKey: String
                do { apiKey = isOpenCode ? "" : try resolveKey() }
                catch { statusLbl?.stringValue = error.localizedDescription; statusLbl?.textColor = .systemRed; return }
                invalidateRequests()
                let requestID = UUID()
                refreshID = requestID
                openCodeTask?.cancel()
                refreshBtn?.isEnabled = false
                picker.emptyMessage = "Loading models…"
                picker.items = []
                if isOpenCode {
                    statusLbl?.stringValue = "Reading OpenCode models…"
                    openCodeTask = Task.detached(priority: .userInitiated) { [weak self] in
                        let result: Result<[String], Error>
                        do { result = .success(try await OpenCodeService().models()) }
                        catch { result = .failure(error) }
                        RunLoop.main.perform(inModes: [.common]) { [weak self] in
                            guard let self, self.refreshID == requestID, self.isOpenCode,
                                  let picker = self.modelPicker else { return }
                            self.refreshBtn?.isEnabled = true
                            switch result {
                            case .success(let names):
                                picker.items = OpenCodeConfiguration.includingSavedVariant(picker.selected, in: names)
                                picker.emptyMessage = "No OpenCode models found"
                                if picker.selected.isEmpty { picker.selected = names.first ?? "" }
                                self.statusLbl?.stringValue = "✓ \(names.count) OpenCode models available"
                                self.statusLbl?.textColor = .secondaryLabelColor
                            case .failure(let error):
                                picker.emptyMessage = "Could not load OpenCode models. Try Refresh."
                                self.statusLbl?.stringValue = error.localizedDescription
                                self.statusLbl?.textColor = .systemRed
                            }
                        }
                    }
                    return
                }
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
                networkTask = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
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
                        guard !self.isOpenCode, self.currentType == backend,
                              self.urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == url,
                              self.keyField?.stringValue == apiKey else {
                            picker.emptyMessage = "Provider changed — refresh models."
                            picker.items = []
                            return
                        }
                        picker.emptyMessage = error != nil ? "Could not load models. Try Refresh." :
                            !(200..<300).contains(status) ? "Could not load models (HTTP \(status))." : "No models found"
                        let manual = self.manualModelField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        picker.items = Array(Set((names + [manual]).filter { !$0.isEmpty && $0.utf8.count <= 1024 })).sorted()
                        if picker.selected.isEmpty, let first = picker.items.first { picker.selected = first }
                    }
                }
                networkTask?.resume()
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
        modelPicker.selected = UserDefaults.standard.string(forKey: cfg.selectedModelKey) ?? ""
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
        testHandler.sourcePopup  = sourcePopup
        testHandler.manualModelField = manualModelField
        testHandler.credentialDraft = BackendCredentialDraft(config: cfg)
        bpHandler.changed = { [weak testHandler] in testHandler?.providerChanged() }
        class URLChangeHandler: NSObject, NSTextFieldDelegate {
            var changed: (() -> Void)?
            func controlTextDidChange(_ notification: Notification) { changed?() }
        }
        let urlChangeHandler = URLChangeHandler()
        urlChangeHandler.changed = { [weak testHandler] in testHandler?.providerChanged() }
        urlField.delegate = urlChangeHandler
        objc_setAssociatedObject(stack, "urlChangeHandler", urlChangeHandler, .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(stack, "testHandler", testHandler, .OBJC_ASSOCIATION_RETAIN)
        testBtn.target    = testHandler
        testBtn.action    = #selector(BackendTestHandler.test)
        refreshBtn.target = testHandler
        refreshBtn.action = #selector(BackendTestHandler.refresh)
        class SourceHandler: NSObject {
            var changed: (() -> Void)?
            @objc func handle() { changed?() }
        }
        let sourceHandler = SourceHandler()
        sourceHandler.changed = {
            let custom = sourcePopup.indexOfSelectedItem == 1
            testHandler.invalidateRequests()
            for control in [backendPopup as NSControl, urlField, keyField, manualModelField] { control.isEnabled = custom }
            openCodeModelField.isEnabled = !custom
            modelPicker.items = []
            modelPicker.emptyMessage = "Refresh models"
            modelPicker.selected = custom && testHandler.credentialDraft?.hasChangedProvider == true ? ""
                : (UserDefaults.standard.string(forKey: custom ? "selectedModel" : "openCodeSelectedModel") ?? "")
            if custom {
                do {
                    _ = try testHandler.resolveKey()
                } catch {
                    statusLbl.stringValue = error.localizedDescription
                    statusLbl.textColor = .systemRed
                    return
                }
            }
            testHandler.refresh()
        }
        sourcePopup.target = sourceHandler
        sourcePopup.action = #selector(SourceHandler.handle)
        objc_setAssociatedObject(stack, "sourceHandler", sourceHandler, .OBJC_ASSOCIATION_RETAIN)
        sourceHandler.handle()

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

        let voiceSettings = OpenSuiteConfig.snapshot(from: .standard)
        let dictationToggle = NSButton(checkboxWithTitle: "Enable system-wide dictation", target: nil, action: nil)
        dictationToggle.state = voiceSettings.dictationEnabled ? .on : .off
        let dictationModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        dictationModePopup.addItems(withTitles: ["Toggle", "Push to talk"])
        dictationModePopup.selectItem(at: voiceSettings.dictationMode == .pushToTalk ? 1 : 0)
        let dictationModeRow = formRow("Dictation", controls: [dictationModePopup])
        let aiCleanupToggle = NSButton(checkboxWithTitle: "AI cleanup after local Whisper", target: nil, action: nil)
        aiCleanupToggle.state = voiceSettings.voiceAICleanup ? .on : .off
        let actionToggle = NSButton(checkboxWithTitle: "Enable cursor-context voice-to-action", target: nil, action: nil)
        actionToggle.state = voiceSettings.voiceActionEnabled ? .on : .off
        let screenToggle = NSButton(checkboxWithTitle: "Include screen context for voice-to-action", target: nil, action: nil)
        screenToggle.state = voiceSettings.voiceScreenContext ? .on : .off
        let dictationRecorder = ShortcutRecorder(storagePrefix: "dictationShortcut", defaultShortcut: .defaultDictation, requiresKey: true)
        let dictationShortcutRow = formRow("Dictate", controls: [dictationRecorder.field])
        let actionRecorder = ShortcutRecorder(storagePrefix: "voiceActionShortcut", defaultShortcut: .defaultVoiceAction, requiresKey: true)
        let actionShortcutRow = formRow("Act", controls: [actionRecorder.field])
        let fnHoldTriggerPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        fnHoldTriggerPopup.addItems(withTitles: [
            FnHoldTrigger.fnControl.settingsTitle,
            FnHoldTrigger.fn.settingsTitle,
            FnHoldTrigger.shortcuts.settingsTitle,
            FnHoldTrigger.off.settingsTitle
        ])
        let triggerIndex: Int
        switch voiceSettings.fnHoldTrigger {
        case .fnControl: triggerIndex = 0
        case .fn: triggerIndex = 1
        case .shortcuts: triggerIndex = 2
        case .off: triggerIndex = 3
        }
        fnHoldTriggerPopup.selectItem(at: triggerIndex)
        let fnHoldTriggerRow = formRow("Push to talk", controls: [fnHoldTriggerPopup])
        let fnHoldModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        fnHoldModePopup.addItems(withTitles: ["Voice-to-Action", "Dictation"])
        fnHoldModePopup.selectItem(at: voiceSettings.fnHoldMode == .dictation ? 1 : 0)
        fnHoldModePopup.isEnabled = voiceSettings.fnHoldTrigger.usesHoldMonitor
        let fnHoldModeRow = formRow("Hold action", controls: [fnHoldModePopup])
        let fnHoldHint = helpText("Default is Hold Fn + Control so a single Fn press still opens the macOS input-source or emoji picker. Hold for about 150 ms to talk, then release. Another non-modifier key during the hold cancels it. Single Fn, Control+Option+Command+V, Control+Option+Command+D, or Off remain available.")
        let talkBackToggle = NSButton(checkboxWithTitle: "Speak voice confirmations and answers", target: nil, action: nil)
        talkBackToggle.state = voiceSettings.voiceTalkBackEnabled ? .on : .off
        let wakeWordToggle = NSButton(checkboxWithTitle: "Hands-free wake word", target: nil, action: nil)
        wakeWordToggle.state = voiceSettings.wakeWordEnabled ? .on : .off
        let wakePhraseField = NSTextField(string: voiceSettings.wakeWordPhrase)
        wakePhraseField.placeholderString = WakeWordMatcher.defaultPhrase
        wakePhraseField.setAccessibilityLabel("Wake phrase")
        let wakePhraseRow = formRow("Wake phrase", controls: [wakePhraseField])
        let wakeHint = helpText("Hold Fn + Control stays the default push-to-talk trigger. Optional hands-free mode listens on this Mac for Hey Ghost, Ultron, Ghostbar, or your custom phrase, then captures the command after about 1.3 seconds of silence. Speech Recognition permission is requested only when you turn wake word on. Talk-back uses the built-in macOS voice and needs no API key.")
        class FnHoldTriggerHandler: NSObject {
            weak var popup: NSPopUpButton?
            @objc func changed(_ sender: NSPopUpButton) {
                popup?.isEnabled = sender.indexOfSelectedItem <= 1
            }
        }
        let fnHoldTriggerHandler = FnHoldTriggerHandler()
        fnHoldTriggerHandler.popup = fnHoldModePopup
        fnHoldTriggerPopup.target = fnHoldTriggerHandler
        fnHoldTriggerPopup.action = #selector(FnHoldTriggerHandler.changed(_:))
        objc_setAssociatedObject(stack, "fnHoldTriggerHandler", fnHoldTriggerHandler, .OBJC_ASSOCIATION_RETAIN)
        let voiceHint = helpText("Dictation inserts cleaned speech into the focused field. Voice-to-action reads the selection and optional screen, then rewrites, drafts, points at UI, updates the task list, runs Hands, prompts OpenCode, or answers in the overlay. Hold Fn + Control after a short press to talk, then release to run the selected action. Control+Option+Command+D and Control+Option+Command+V stay available. Both stay off until enabled. Optional OpenSuite settings live in ~/.config/opensuite/config.json.")
        objc_setAssociatedObject(stack, "dictationRecorder", dictationRecorder, .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(stack, "actionRecorder", actionRecorder, .OBJC_ASSOCIATION_RETAIN)

        let hoverToggle = NSButton(checkboxWithTitle: "Show notch hover line", target: nil, action: nil)
        hoverToggle.state = voiceSettings.notchHoverLineEnabled ? .on : .off
        let taskToggle = NSButton(checkboxWithTitle: "Enable notch task list", target: nil, action: nil)
        taskToggle.state = voiceSettings.taskListEnabled ? .on : .off
        let handsToggle = NSButton(checkboxWithTitle: "Enable Hands mode", target: nil, action: nil)
        handsToggle.state = voiceSettings.handsModeEnabled ? .on : .off
        let confirmRiskyToggle = NSButton(checkboxWithTitle: "Confirm before risky actions", target: nil, action: nil)
        confirmRiskyToggle.state = voiceSettings.handsConfirmRisky ? .on : .off
        let notchHint = helpText("The hover line hugs the MacBook notch, retracts when idle, and expands when the mouse approaches. Click the line to open chat; click the chevron for tasks. Overlays stay hidden from screen sharing while stealth mode is on.")
        let handsHint = helpText("When Hands mode is on, voice-to-action can open apps, click, type, and scroll through a multi-step screen loop. Escape, Stop, or moving the mouse aborts. Risky deletes, sends, and submits ask first when confirmation is on. Shell commands stay blocked.")
        let resetBtn = NSButton(title: "Reset Settings to Defaults", target: nil, action: nil)
        resetBtn.bezelStyle = .rounded
        let resetHint = helpText("Restores hotkeys, notch, voice, view, and Hands defaults, including Hold Fn + Control and Hands mode on. Saved Keychain API keys and OpenCode provider discovery stay in place.")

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

        let permissionsChecklist = PermissionsChecklistView(frame: .zero)
        permissionsChecklist.onRequest = { permission in
            RequiredPermissions.request(permission)
        }
        permissionsChecklist.startPolling()
        addSection("Required Permissions", separated: false)
        addFormView(permissionsChecklist)
        addSection("Connection")
        for view in [sourceRow, sourceHint, backendRow, urlRow, hint, keyRow, manualModelRow, openCodeModelRow, testRow, modelsRow] { addFormView(view) }
        addSection("Shortcuts")
        for view in [shortcutRow, shortcutHint, captureRow, captureHint, toggleRow, toggleHint] { addFormView(view) }
        for row in [shortcutRow, captureRow, toggleRow] { stack.setCustomSpacing(4, after: row) }
        addSection("Voice")
        for view in [dictationToggle, dictationModeRow, dictationShortcutRow, aiCleanupToggle, actionToggle, screenToggle, actionShortcutRow, fnHoldTriggerRow, fnHoldModeRow, fnHoldHint, talkBackToggle, wakeWordToggle, wakePhraseRow, wakeHint, voiceHint] {
            addFormView(view)
        }
        addSection("Notch")
        for view in [hoverToggle, taskToggle, notchHint, handsToggle, confirmRiskyToggle, handsHint] {
            addFormView(view)
        }
        addSection("Reset")
        for view in [resetBtn, resetHint] {
            addFormView(view)
        }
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
            if sourcePopup.indexOfSelectedItem == 1 { testHandler.providerChanged() }
            var newCfg = BackendConfig(
                type: preset.type,
                url: urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                apiKey: keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                source: sourcePopup.indexOfSelectedItem == 0 ? .openCode : .custom,
                manualModel: manualModelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if newCfg.url.isEmpty { newCfg.url = preset.url }
            do {
                if newCfg.source == .custom { newCfg.apiKey = try testHandler.resolveKey() }
                guard newCfg.manualModel.utf8.count <= 1024 else { throw OpenCodeError("The model ID must be at most 1024 bytes.") }
                let selected = newCfg.source == .openCode
                    ? try OpenCodeConfiguration.selectedModel(override: openCodeModelField.stringValue, picked: modelPicker.selected)
                    : (!newCfg.manualModel.isEmpty ? newCfg.manualModel : modelPicker.selected)
                try BackendConfig.save(newCfg)
                if newCfg.source == .openCode {
                    UserDefaults.standard.set(openCodeModelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "openCodeModelOverride")
                }
                if !selected.isEmpty { UserDefaults.standard.set(selected, forKey: newCfg.selectedModelKey) }
                var voice = GhostbarVoiceSettings.defaults
                voice.dictationEnabled = dictationToggle.state == .on
                voice.dictationMode = dictationModePopup.indexOfSelectedItem == 1 ? .pushToTalk : .toggle
                voice.voiceAICleanup = aiCleanupToggle.state == .on
                voice.voiceActionEnabled = actionToggle.state == .on
                voice.voiceScreenContext = screenToggle.state == .on
                voice.stealthMode = true
                voice.notchHoverLineEnabled = hoverToggle.state == .on
                voice.taskListEnabled = taskToggle.state == .on
                voice.handsModeEnabled = handsToggle.state == .on
                voice.handsConfirmRisky = confirmRiskyToggle.state == .on
                switch fnHoldTriggerPopup.indexOfSelectedItem {
                case 1: voice.fnHoldTrigger = .fn
                case 2: voice.fnHoldTrigger = .shortcuts
                case 3: voice.fnHoldTrigger = .off
                default: voice.fnHoldTrigger = .fnControl
                }
                voice.fnHoldMode = voice.fnHoldTrigger.usesHoldMonitor
                    ? (fnHoldModePopup.indexOfSelectedItem == 1 ? .dictation : .action)
                    : .off
                voice.voiceTalkBackEnabled = talkBackToggle.state == .on
                voice.wakeWordEnabled = wakeWordToggle.state == .on
                let typedPhrase = wakePhraseField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                voice.wakeWordPhrase = typedPhrase.isEmpty ? WakeWordMatcher.defaultPhrase : typedPhrase
                UserDefaults.standard.set(voice.dictationEnabled, forKey: "dictationEnabled")
                UserDefaults.standard.set(voice.dictationMode.rawValue, forKey: "dictationMode")
                UserDefaults.standard.set(voice.voiceAICleanup, forKey: "voiceAICleanup")
                UserDefaults.standard.set(voice.voiceActionEnabled, forKey: "voiceActionEnabled")
                UserDefaults.standard.set(voice.voiceScreenContext, forKey: "voiceScreenContext")
                UserDefaults.standard.set(voice.notchHoverLineEnabled, forKey: "notchHoverLineEnabled")
                UserDefaults.standard.set(voice.taskListEnabled, forKey: "taskListEnabled")
                UserDefaults.standard.set(voice.handsModeEnabled, forKey: "handsModeEnabled")
                UserDefaults.standard.set(voice.handsConfirmRisky, forKey: "handsConfirmRisky")
                UserDefaults.standard.set(voice.fnHoldMode.rawValue, forKey: "fnHoldMode")
                UserDefaults.standard.set(voice.fnHoldTrigger.rawValue, forKey: "fnHoldTrigger")
                UserDefaults.standard.set(voice.voiceTalkBackEnabled, forKey: "voiceTalkBackEnabled")
                UserDefaults.standard.set(voice.wakeWordEnabled, forKey: "wakeWordEnabled")
                UserDefaults.standard.set(voice.wakeWordPhrase, forKey: "wakeWordPhrase")
                try? OpenSuiteConfig.writeGhostbar(voice)
                if voice.wakeWordEnabled {
                    WakeWordListener.requestSpeechAccess { _ in }
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in }
                    }
                }
                if voice.dictationEnabled || voice.voiceActionEnabled || voice.handsModeEnabled || voice.fnHoldTrigger.usesHoldMonitor, !AccessibilityBridge.isTrusted {
                    AccessibilityBridge.requestTrust()
                }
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

        class ResetHandler: NSObject {
            var onReset: (() -> Void)?
            @objc func reset() { onReset?() }
        }
        let resetHandler = ResetHandler()
        resetHandler.onReset = {
            let alert = NSAlert()
            alert.messageText = "Reset Settings to Defaults?"
            alert.informativeText = "Hotkeys, notch, voice, view, and Hands return to the current defaults. Saved Keychain API keys and OpenCode models stay in place."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Reset")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            SettingsReset.apply(to: UserDefaults.standard)
            saved = true
            NSApp.stopModal()
        }
        resetBtn.target = resetHandler
        resetBtn.action = #selector(ResetHandler.reset)
        objc_setAssociatedObject(panel, "resetHandler", resetHandler, .OBJC_ASSOCIATION_RETAIN)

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
        let keyViews: [NSView] = [sourcePopup, backendPopup, urlField, keyField, manualModelField, openCodeModelField, testBtn, modelPicker.button,
                                  refreshBtn, sysTextView, shotDefaultBtn, shotTextView, cancelBtn, saveBtn]
        panel.autorecalculatesKeyViewLoop = false
        for (index, view) in keyViews.enumerated() {
            view.nextKeyView = keyViews[(index + 1) % keyViews.count]
        }

        objc_setAssociatedObject(panel, "btnHandler", btnHandler, .OBJC_ASSOCIATION_RETAIN)
        panel.initialFirstResponder = urlField

        NSApp.runModal(for: panel)
        permissionsChecklist.stopPolling()
        panel.orderOut(nil)
        modelPicker.close()
        testHandler.invalidateRequests()
        NSApp.activate(ignoringOtherApps: true)

        if saved {
            let sysPrompt = sysTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(sysPrompt.isEmpty ? nil : sysPrompt, forKey: "systemPrompt")
            let shotPrompt = shotTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(shotPrompt.isEmpty ? nil : shotPrompt, forKey: "screenshotPrompt")
            chatWindow?.webView.sendScreenshotPrompt()
            chatWindow?.webView.sendSavedModel()
            chatWindow?.webView.fetchModels()
            chatWindow?.webView.sendShortcut()
            globalHotKey?.register(.toggle)
            desktopVoice.reload()
            notchUX.reload()
        }
    }

    @objc func quit() { NSApp.terminate(nil) }
}
