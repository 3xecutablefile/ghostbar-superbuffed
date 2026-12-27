import Foundation

struct PointD: Equatable {
    var x: Double
    var y: Double
}

struct RectD: Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var minX: Double { x }
    var minY: Double { y }
    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

struct ScreenGeometry: Equatable {
    var frame: RectD
    var backingScale: Double
}

struct CaptureGeometry: Equatable {
    var pixelWidth: Double
    var pixelHeight: Double
    var unionFrame: RectD
}

struct VisionHit: Equatable {
    var found: Bool
    var x: Double
    var y: Double
    var label: String
}

// Maps Accessibility (top-left Quartz), screenshot pixels, and normalized vision
// coordinates onto AppKit screen points (bottom-left origin).
enum PointerCoordinateMapper {
    static func primaryScreen(in screens: [ScreenGeometry]) -> ScreenGeometry? {
        screens.first { $0.frame.x == 0 && $0.frame.y == 0 } ?? screens.first
    }

    static func axPointToAppKit(_ point: PointD, screens: [ScreenGeometry]) -> PointD {
        let primaryMaxY = primaryScreen(in: screens)?.frame.maxY ?? 0
        return PointD(x: point.x, y: primaryMaxY - point.y)
    }

    static func axRectToAppKit(_ rect: RectD, screens: [ScreenGeometry]) -> RectD {
        let primaryMaxY = primaryScreen(in: screens)?.frame.maxY ?? 0
        return RectD(x: rect.x, y: primaryMaxY - rect.y - rect.height, width: rect.width, height: rect.height)
    }

    static func axRectCenterToAppKit(_ rect: RectD, screens: [ScreenGeometry]) -> PointD {
        let mapped = axRectToAppKit(rect, screens: screens)
        return PointD(x: mapped.midX, y: mapped.midY)
    }

    static func visionNormalizedToAppKit(x: Double, y: Double, capture: CaptureGeometry) -> PointD {
        let nx = min(1, max(0, x))
        let ny = min(1, max(0, y))
        return PointD(
            x: capture.unionFrame.minX + nx * capture.unionFrame.width,
            y: capture.unionFrame.maxY - ny * capture.unionFrame.height
        )
    }

    static func visionPixelToAppKit(x: Double, y: Double, capture: CaptureGeometry) -> PointD {
        let width = max(capture.pixelWidth, 1)
        let height = max(capture.pixelHeight, 1)
        return visionNormalizedToAppKit(x: x / width, y: y / height, capture: capture)
    }

    // CGEvent / Quartz uses a top-left origin on the primary display.
    static func appKitPointToQuartz(_ point: PointD, screens: [ScreenGeometry]) -> PointD {
        let primaryMaxY = primaryScreen(in: screens)?.frame.maxY ?? 0
        return PointD(x: point.x, y: primaryMaxY - point.y)
    }

    static func visionNormalizedToQuartz(x: Double, y: Double, capture: CaptureGeometry, screens: [ScreenGeometry]) -> PointD {
        appKitPointToQuartz(visionNormalizedToAppKit(x: x, y: y, capture: capture), screens: screens)
    }

    static func visionPixelToQuartz(x: Double, y: Double, capture: CaptureGeometry, screens: [ScreenGeometry]) -> PointD {
        appKitPointToQuartz(visionPixelToAppKit(x: x, y: y, capture: capture), screens: screens)
    }

    static func handsPointToQuartz(x: Double, y: Double, normalized: Bool, capture: CaptureGeometry, screens: [ScreenGeometry]) -> PointD {
        if normalized {
            return visionNormalizedToQuartz(x: x, y: y, capture: capture, screens: screens)
        }
        if x > 1 || y > 1 {
            return visionPixelToQuartz(x: x, y: y, capture: capture, screens: screens)
        }
        return visionNormalizedToQuartz(x: x, y: y, capture: capture, screens: screens)
    }

    static func axRectCenterToQuartz(_ rect: RectD) -> PointD {
        PointD(x: rect.midX, y: rect.midY)
    }

    static func clamp(_ point: PointD, screens: [ScreenGeometry]) -> PointD {
        guard !screens.isEmpty else { return point }
        if screens.contains(where: { contains($0.frame, point) }) { return point }
        var best = point
        var bestDistance = Double.greatestFiniteMagnitude
        for screen in screens {
            let x = min(max(point.x, screen.frame.minX), screen.frame.maxX)
            let y = min(max(point.y, screen.frame.minY), screen.frame.maxY)
            let dx = point.x - x
            let dy = point.y - y
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                best = PointD(x: x, y: y)
            }
        }
        return best
    }

    static func parseVisionJSON(_ raw: String) -> VisionHit? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(trimmed[start...end])
        guard let data = slice.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let found = bool(json["found"]) ?? (json["x"] != nil && json["y"] != nil)
        let x = double(json["x"]) ?? 0
        let y = double(json["y"]) ?? 0
        let label = (json["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if found && (x.isNaN || y.isNaN) { return nil }
        return VisionHit(found: found, x: x, y: y, label: label)
    }

    private static func contains(_ rect: RectD, _ point: PointD) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }

    private static func double(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }
}
