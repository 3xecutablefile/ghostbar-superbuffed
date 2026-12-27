import AppKit
import ApplicationServices

struct HandsObservation {
    var appName: String
    var bundleID: String
    var tree: String
    var png: Data?
}

enum HandsObserver {
    static func observe(limit: Int = 80) async -> HandsObservation {
        let app = NSWorkspace.shared.frontmostApplication
        let tree = summarizeFrontmost(limit: limit)
        let png = await HandsScreenCapture.capturePNG()
        return HandsObservation(
            appName: app?.localizedName ?? "",
            bundleID: app?.bundleIdentifier ?? "",
            tree: tree,
            png: png
        )
    }

    static func summarizeFrontmost(limit: Int = 80) -> String {
        guard AccessibilityBridge.isTrusted, let app = NSWorkspace.shared.frontmostApplication else {
            return "(Accessibility tree unavailable)"
        }
        var lines: [String] = []
        var visited = 0
        let root = AXUIElementCreateApplication(app.processIdentifier)
        walk(root, depth: 0, visited: &visited, limit: limit, lines: &lines)
        if lines.isEmpty { return "(no accessible controls)" }
        return lines.joined(separator: "\n")
    }

    private static func walk(_ element: AXUIElement, depth: Int, visited: inout Int, limit: Int, lines: inout [String]) {
        guard depth <= 10, visited < limit else { return }
        visited += 1
        let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? "element"
        let title = firstString(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute]) ?? ""
        if let rect = frame(of: element), rect.width > 1, rect.height > 1, !title.isEmpty || role.contains("Button") || role.contains("Text") {
            let screens = ScreenGeometryCapture.screens()
            let capture = CaptureGeometry(
                pixelWidth: ScreenGeometryCapture.unionFrame().width,
                pixelHeight: ScreenGeometryCapture.unionFrame().height,
                unionFrame: ScreenGeometryCapture.unionFrame()
            )
            let appKit = PointerCoordinateMapper.axRectCenterToAppKit(rect, screens: screens)
            let union = capture.unionFrame
            let nx = union.width > 0 ? (appKit.x - union.minX) / union.width : 0
            let ny = union.height > 0 ? (union.maxY - appKit.y) / union.height : 0
            let label = title.isEmpty ? role : "\(role) \"\(title)\""
            lines.append(String(format: "%@ @ (%.3f, %.3f) ax(%.0f,%.0f,%.0f,%.0f)", label, nx, ny, rect.x, rect.y, rect.width, rect.height))
        }
        var children: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let array = children as? [AXUIElement] else { return }
        for child in array.prefix(40) {
            walk(child, depth: depth + 1, visited: &visited, limit: limit, lines: &lines)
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
