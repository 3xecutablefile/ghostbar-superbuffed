import AppKit
import ApplicationServices

enum AXTreeSnapshot {
    static func capture(limit: Int = 160) -> [AXIndexedElement] {
        guard AccessibilityBridge.isTrusted else { return [] }
        var elements: [AXIndexedElement] = []
        var visited = 0
        if let app = NSWorkspace.shared.frontmostApplication {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            walk(root, depth: 0, visited: &visited, limit: limit, elements: &elements)
        }
        let system = AXUIElementCreateSystemWide()
        var menuBar: AnyObject?
        if AXUIElementCopyAttributeValue(system, kAXMenuBarAttribute as CFString, &menuBar) == .success,
           let menuBar {
            walk(menuBar as! AXUIElement, depth: 0, visited: &visited, limit: limit, elements: &elements)
        }
        return elements
    }

    static func render(_ elements: [AXIndexedElement]) -> String {
        if elements.isEmpty { return "(no accessible controls)" }
        return elements.map { element in
            let title = element.title.isEmpty ? element.role : "\(element.role) \"\(element.title)\""
            return String(
                format: "[%d] %@ ax(%.0f,%.0f,%.0f,%.0f)",
                element.index, title, element.rect.x, element.rect.y, element.rect.width, element.rect.height
            )
        }.joined(separator: "\n")
    }

    private static func walk(_ element: AXUIElement, depth: Int, visited: inout Int, limit: Int,
                             elements: inout [AXIndexedElement]) {
        guard depth <= 12, visited < limit else { return }
        visited += 1
        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? "AXElement"
        let title = firstString(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
                                          kAXValueAttribute, kAXRoleDescriptionAttribute]) ?? ""
        if let rect = frame(of: element), rect.width > 1, rect.height > 1,
           !title.isEmpty || role.contains("Button") || role.contains("Menu") || role.contains("Tab") {
            elements.append(AXIndexedElement(index: elements.count, role: role, title: title, rect: rect))
        }
        var children: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let array = children as? [AXUIElement] else { return }
        for child in array.prefix(80) {
            walk(child, depth: depth + 1, visited: &visited, limit: limit, elements: &elements)
        }
    }

    private static func frame(of element: AXUIElement) -> RectD? {
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return RectD(x: Double(point.x), y: Double(point.y), width: Double(size.width), height: Double(size.height))
    }

    private static func firstString(_ element: AXUIElement, _ names: [String]) -> String? {
        for name in names {
            if let value = stringAttribute(element, name as CFString), !value.isEmpty { return value }
        }
        return nil
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: CFString) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}
