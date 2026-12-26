import AppKit

@MainActor
final class NotchTaskList: NSObject, NSTextFieldDelegate {
    private var panel: NSPanel?
    private var store = TaskListStore()
    private let list = NSStackView()
    private let field = NSTextField()
    var onChange: (() -> Void)?

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    func show(prefill: String? = nil) {
        store = TaskListStore()
        ensurePanel()
        reloadRows()
        if let prefill, !prefill.isEmpty { field.stringValue = prefill }
        position()
        panel?.sharingType = OpenSuiteConfig.snapshot(from: .standard).stealthMode ? .none : .readOnly
        panel?.orderFrontRegardless()
        panel?.makeKey()
        panel?.makeFirstResponder(field)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    @discardableResult
    func add(_ title: String) -> NotchTask {
        store = TaskListStore()
        let task = store.add(title)
        try? store.save()
        if isVisible { reloadRows() }
        onChange?()
        return task
    }

    func reloadFromDisk() {
        store = TaskListStore()
        if isVisible { reloadRows() }
    }

    private func ensurePanel() {
        if panel != nil { return }
        let window = TaskPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 320),
                               styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.level = ChatWindow.pinnedLevel
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.onCancel = { [weak self] in self?.hide() }

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 320))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.92).cgColor
        root.layer?.cornerRadius = 16
        root.layer?.masksToBounds = true

        let title = NSTextField(labelWithString: "Tasks")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .white
        title.frame = NSRect(x: 16, y: 288, width: 200, height: 18)

        field.placeholderString = "Add a task"
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.backgroundColor = NSColor.white.withAlphaComponent(0.08)
        field.isBordered = false
        field.focusRingType = .none
        field.delegate = self
        field.frame = NSRect(x: 12, y: 252, width: 256, height: 26)
        field.target = self
        field.action = #selector(commitField)

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 6
        let scroll = NSScrollView(frame: NSRect(x: 8, y: 12, width: 264, height: 232))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.contentView.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor, constant: 4),
            list.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor, constant: -4),
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor, constant: 4),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor, constant: -8)
        ])

        root.addSubview(title)
        root.addSubview(field)
        root.addSubview(scroll)
        window.contentView = root
        panel = window
    }

    private func position() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, 0)
        let x = screen.frame.midX - panel.frame.width / 2
        let y = top - panel.frame.height - 10
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    private func reloadRows() {
        list.arrangedSubviews.forEach {
            list.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        if store.items.isEmpty {
            let empty = NSTextField(labelWithString: "No tasks yet. Add one above or say “add … to my list”.")
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = NSColor.white.withAlphaComponent(0.7)
            empty.maximumNumberOfLines = 3
            list.addArrangedSubview(empty)
            return
        }
        for item in store.items.reversed() {
            let row = NSButton(checkboxWithTitle: item.title, target: self, action: #selector(toggleItem(_:)))
            row.identifier = NSUserInterfaceItemIdentifier(item.id)
            row.state = item.done ? .on : .off
            row.font = .systemFont(ofSize: 13)
            if item.done {
                row.attributedTitle = NSAttributedString(string: item.title, attributes: [
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.white.withAlphaComponent(0.55),
                    .font: NSFont.systemFont(ofSize: 13)
                ])
            } else {
                row.contentTintColor = .white
            }
            list.addArrangedSubview(row)
        }
    }

    @objc private func commitField() {
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        _ = add(title)
        field.stringValue = ""
        reloadRows()
    }

    @objc private func toggleItem(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        store.setDone(id: id, done: sender.state == .on)
        try? store.save()
        reloadRows()
        onChange?()
    }
}

private final class TaskPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
