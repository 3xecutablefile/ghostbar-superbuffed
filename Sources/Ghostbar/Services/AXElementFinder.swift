import AppKit
import ApplicationServices

struct AXElementHit: Equatable {
    var title: String
    var role: String
    var rect: RectD
    var score: Double
}

enum AXElementFinder {
    static func find(target: String, limit: Int = 400) -> AXElementHit? {
        guard AccessibilityBridge.isTrusted else { return nil }
        var best: AXElementHit?
        var visited = 0
        if let app = NSWorkspace.shared.frontmostApplication {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            walk(root, target: target, depth: 0, visited: &visited, limit: limit, best: &best)
        }
        let system = AXUIElementCreateSystemWide()
        var menuBar: AnyObject?
        if AXUIElementCopyAttributeValue(system, kAXMenuBarAttribute as CFString, &menuBar) == .success,
           let menuBar {
            walk(menuBar as! AXUIElement, target: target, depth: 0, visited: &visited, limit: limit, best: &best)
        }
        guard let best, best.score >= 0.5 else { return nil }
        return best
    }

    private static func walk(_ element: AXUIElement, target: String, depth: Int, visited: inout Int,
                             limit: Int, best: inout AXElementHit?) {
        guard depth <= 12, visited < limit else { return }
        visited += 1
        let title = firstString(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
                                          kAXValueAttribute, kAXRoleDescriptionAttribute])
        if let title, !title.isEmpty {
            let score = SpatialQuery.matchScore(query: target, candidate: title)
            if score > (best?.score ?? 0), let rect = frame(of: element), rect.width > 1, rect.height > 1 {
                best = AXElementHit(title: title, role: stringAttribute(element, kAXRoleAttribute as CFString) ?? "",
                                    rect: rect, score: score)
            }
        }
        var children: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let array = children as? [AXUIElement] else { return }
        for child in array.prefix(80) {
            walk(child, target: target, depth: depth + 1, visited: &visited, limit: limit, best: &best)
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

enum ScreenGeometryCapture {
    static func screens() -> [ScreenGeometry] {
        NSScreen.screens.map {
            ScreenGeometry(
                frame: RectD(x: Double($0.frame.origin.x), y: Double($0.frame.origin.y),
                             width: Double($0.frame.width), height: Double($0.frame.height)),
                backingScale: Double($0.backingScaleFactor)
            )
        }
    }

    static func unionFrame() -> RectD {
        let frames = screens().map(\.frame)
        guard let first = frames.first else { return RectD(x: 0, y: 0, width: 1440, height: 900) }
        let minX = frames.map(\.minX).min() ?? first.minX
        let minY = frames.map(\.minY).min() ?? first.minY
        let maxX = frames.map(\.maxX).max() ?? first.maxX
        let maxY = frames.map(\.maxY).max() ?? first.maxY
        return RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func captureGeometry(imagePNG: Data?) -> CaptureGeometry {
        let union = unionFrame()
        var pixelWidth = union.width
        var pixelHeight = union.height
        if let imagePNG, let image = NSImage(data: imagePNG) {
            pixelWidth = Double(image.size.width)
            pixelHeight = Double(image.size.height)
            if let rep = image.representations.first {
                pixelWidth = Double(rep.pixelsWide)
                pixelHeight = Double(rep.pixelsHigh)
            }
        }
        return CaptureGeometry(pixelWidth: max(pixelWidth, 1), pixelHeight: max(pixelHeight, 1), unionFrame: union)
    }
}
