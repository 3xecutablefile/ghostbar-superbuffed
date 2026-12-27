import AppKit

@MainActor
final class PermissionsChecklistView: NSStackView {
    var onRequest: ((RequiredPermission) -> Void)?
    private var rows: [RequiredPermission: PermissionRowView] = [:]
    private let headline = NSTextField(labelWithString: "Required Permissions")
    private let subtitle = NSTextField(wrappingLabelWithString:
        "Ghostbar needs Accessibility, Microphone, and Screen & System Audio Recording for voice, Hands, and screen highlights.")
    private let footer = NSTextField(labelWithString: "")
    private var poll: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .vertical
        alignment = .leading
        spacing = 10

        headline.font = .systemFont(ofSize: 15, weight: .semibold)
        headline.textColor = .labelColor
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = .secondaryLabelColor
        footer.font = .systemFont(ofSize: 13, weight: .medium)
        footer.textColor = .secondaryLabelColor

        addArrangedSubview(headline)
        addArrangedSubview(subtitle)
        subtitle.widthAnchor.constraint(equalTo: widthAnchor).isActive = true

        for permission in RequiredPermission.allCases {
            let row = PermissionRowView(permission: permission)
            row.onEnable = { [weak self] in
                self?.onRequest?(permission)
            }
            rows[permission] = row
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        addArrangedSubview(footer)
        refresh(RequiredPermissions.snapshot())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func startPolling() {
        stopPolling()
        refresh(RequiredPermissions.snapshot())
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(RequiredPermissions.snapshot())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    func stopPolling() {
        poll?.invalidate()
        poll = nil
    }

    func refresh(_ status: RequiredPermissionsStatus) {
        for permission in RequiredPermission.allCases {
            rows[permission]?.apply(granted: status.isGranted(permission))
        }
        if status.isReady {
            footer.stringValue = "All set!"
            footer.textColor = .systemGreen
        } else {
            footer.stringValue = "\(status.missing.count) permission\(status.missing.count == 1 ? "" : "s") still needed."
            footer.textColor = .secondaryLabelColor
        }
    }
}

@MainActor
private final class PermissionRowView: NSView {
    var onEnable: (() -> Void)?
    private let badge = NSTextField(labelWithString: "✗")
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Enable", target: nil, action: nil)
    private let permission: RequiredPermission

    init(permission: RequiredPermission) {
        self.permission = permission
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55).cgColor

        badge.font = .systemFont(ofSize: 16, weight: .bold)
        badge.alignment = .center
        title.stringValue = permission.title
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.stringValue = permission.detail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        button.title = permission.actionTitle
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(enablePressed)
        button.setAccessibilityLabel(permission.actionTitle)

        for view in [badge, title, detail, button] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 22),
            title.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 8),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            title.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            detail.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -8),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 168)
        ])
        apply(granted: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(granted: Bool) {
        badge.stringValue = granted ? "✓" : "✗"
        badge.textColor = granted ? .systemGreen : .systemRed
        button.isEnabled = !granted
        button.title = granted ? "Granted" : permission.actionTitle
        setAccessibilityLabel("\(permission.title) \(granted ? "granted" : "missing")")
    }

    @objc private func enablePressed() {
        onEnable?()
    }
}

@MainActor
final class PermissionsSetupPanel {
    var onStatusChange: (() -> Void)?
    private var panel: NSPanel?
    private var checklist: PermissionsChecklistView?
    private var poll: Timer?
    private var dismissWork: DispatchWorkItem?

    func show() {
        dismissWork?.cancel()
        dismissWork = nil
        ensurePanel()
        checklist?.startPolling()
        startPolling()
        refresh()
        panel?.center()
        panel?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        dismissWork?.cancel()
        dismissWork = nil
        stopPolling()
        checklist?.stopPolling()
        panel?.orderOut(nil)
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = "Required Permissions"
        window.isReleasedWhenClosed = false
        window.level = ChatWindow.settingsLevel
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.sharingType = .none

        let checklist = PermissionsChecklistView(frame: .zero)
        checklist.translatesAutoresizingMaskIntoConstraints = false
        checklist.onRequest = { permission in
            RequiredPermissions.request(permission)
        }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        content.addSubview(checklist)
        NSLayoutConstraint.activate([
            checklist.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            checklist.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            checklist.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            checklist.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16)
        ])
        window.contentView = content
        panel = window
        self.checklist = checklist
    }

    private func startPolling() {
        stopPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func stopPolling() {
        poll?.invalidate()
        poll = nil
    }

    private func refresh() {
        let status = RequiredPermissions.snapshot()
        checklist?.refresh(status)
        onStatusChange?()
        guard status.isReady else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        dismissWork?.cancel()
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }
}
