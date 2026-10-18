import AppKit

private final class ModelSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ModelSearchBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        NSColor.controlBackgroundColor.setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

class PrivateDropdown: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    let button: NSButton
    private let panel: NSPanel
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let searchField = NSSearchField()
    private let statusLabel = NSTextField(labelWithString: "")
    private var isClosing = false
    private(set) var filteredItems: [String] = []

    var items: [String] = [] { didSet { filter(searchField.stringValue) } }
    var emptyMessage = "No models available" { didSet { filter(searchField.stringValue) } }
    var selected: String = "" { didSet { updateButtonTitle() } }

    override init() {
        button = NSButton(title: "—  ▾", target: nil, action: nil)
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 14)
        button.controlSize = .large
        button.alignment = .left
        button.cell?.lineBreakMode = .byTruncatingMiddle
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.frame = NSRect(x: 0, y: 0, width: 280, height: 32)
        button.setAccessibilityLabel("Choose model")

        let col = NSTableColumn(identifier: .init("item"))
        col.width = 320
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 36
        tableView.style = .fullWidth
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.allowsEmptySelection = true
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.setAccessibilityLabel("Models")
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        searchField.placeholderString = "Search models…"
        searchField.font = .systemFont(ofSize: 14)
        searchField.controlSize = .large
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityLabel("Search models")
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        panel = ModelSearchPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.sharingType = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .popUpMenu
        panel.worksWhenModal = true
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        super.init()

        let content = ModelSearchBackground(frame: panel.contentRect(forFrameRect: panel.frame))
        content.wantsLayer = true
        content.layer?.cornerRadius = 14
        content.layer?.masksToBounds = true
        panel.contentView = content
        for view in [searchField, statusLabel, scrollView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            searchField.heightAnchor.constraint(equalToConstant: 32),
            statusLabel.leadingAnchor.constraint(equalTo: searchField.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: searchField.trailingAnchor),
            statusLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            statusLabel.heightAnchor.constraint(equalToConstant: 18),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 4),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            scrollView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8)
        ])
        panel.delegate = self
        searchField.delegate = self
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        button.target = self
        button.action = #selector(toggle)
    }

    private func updateButtonTitle() {
        button.title = (selected.isEmpty ? "—" : selected) + "  ▾"
        button.toolTip = selected
    }

    func filter(_ query: String) {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        filteredItems = items.filter { id in terms.allSatisfy { id.localizedCaseInsensitiveContains($0) } }
        tableView.reloadData()
        if filteredItems.isEmpty { tableView.deselectAll(nil) }
        else { selectRow(filteredItems.firstIndex(of: selected) ?? 0) }
        statusLabel.stringValue = items.isEmpty ? emptyMessage : filteredItems.isEmpty ? "No matching models" :
            "\(filteredItems.count) of \(items.count) models"
    }

    func controlTextDidChange(_ notification: Notification) { filter(searchField.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)): selectRow(tableView.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): selectRow(tableView.selectedRow - 1)
        case #selector(NSResponder.insertNewline(_:)): chooseRow(tableView.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    private func selectRow(_ index: Int) {
        guard !filteredItems.isEmpty else { return }
        let row = max(0, min(index, filteredItems.count - 1))
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc func toggle() {
        if panel.isVisible { close(); return }
        guard let win = button.window, let screen = win.screen ?? NSScreen.main else { return }
        searchField.stringValue = ""
        filter("")
        let anchor = win.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let height = min(380, visible.height, CGFloat(max(items.count, 1)) * 36 + 92)
        let width = min(max(anchor.width, 360), visible.width)
        let x = max(visible.minX, min(anchor.minX, visible.maxX - width))
        let proposedY = anchor.minY - height >= visible.minY ? anchor.minY - height : anchor.maxY
        let y = max(visible.minY, min(proposedY, visible.maxY - height))
        panel.appearance = win.appearance
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        win.addChildWindow(panel, ordered: .above)
        // Adding a child first inherits its parent's level; raise it only after attaching.
        panel.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, win.level.rawValue + 1))
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
    }

    @objc private func rowClicked() { chooseRow(tableView.clickedRow) }

    private func chooseRow(_ index: Int) {
        guard filteredItems.indices.contains(index) else { return }
        selected = filteredItems[index]
        close()
    }

    func close() {
        guard !isClosing else { return }
        isClosing = true
        defer { isClosing = false }
        if let parent = panel.parent { parent.removeChildWindow(panel) }
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { if panel.isVisible { close() } }
    func numberOfRows(in tableView: NSTableView) -> Int { filteredItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filteredItems.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView)
            ?? NSTableCellView()
        if cell.textField == nil {
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 14)
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            cell.identifier = identifier
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        cell.textField?.stringValue = filteredItems[row]
        cell.toolTip = filteredItems[row]
        return cell
    }
}
