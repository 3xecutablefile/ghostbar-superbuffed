import Foundation

struct AXIndexedElement: Equatable {
    var index: Int
    var role: String
    var title: String
    var rect: RectD
}

struct HighlightAction: Equatable {
    var elementIndex: Int?
    var rect: RectD?
    var normalized: Bool
    var label: String
    var message: String
}

enum HighlightSpeech {
    static func pointer(label: String, modelMessage: String) -> String {
        let trimmed = modelMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Right here." }
        return "Right here — click \(name)"
    }
}

enum HighlightActionParser {
    static func parse(_ raw: String) -> HighlightAction? {
        guard let slice = extractJSONObject(raw),
              let data = slice.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parse(json)
    }

    static func extractJSONObject(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fence = text.range(of: "```") {
            let after = text[fence.upperBound...]
            if let newline = after.firstIndex(of: "\n") {
                let body = after[after.index(after: newline)...]
                if let close = body.range(of: "```") {
                    text = String(body[..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    static func parse(_ json: [String: Any]) -> HighlightAction? {
        let rawKind = string(json["action"]) ?? string(json["type"]) ?? string(json["kind"]) ?? ""
        let kind = rawKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: "_")
        let looksLikeHighlight = kind.isEmpty || kind == "highlight" || kind == "point" || kind == "locate"
        guard looksLikeHighlight else { return nil }

        var action = HighlightAction(
            elementIndex: int(json["elementIndex"]) ?? int(json["element_index"]) ?? int(json["index"]),
            rect: nil,
            normalized: bool(json["normalized"]) ?? false,
            label: string(json["label"]) ?? "",
            message: string(json["message"]) ?? string(json["summary"]) ?? ""
        )

        if let element = json["element"] as? [String: Any], let rect = rect(from: element) {
            action.rect = rect
        } else if let rect = rect(from: json) {
            action.rect = rect
        } else if let x = double(json["x"]), let y = double(json["y"]) {
            let explicitWidth = double(json["width"]) ?? double(json["w"])
            let explicitHeight = double(json["height"]) ?? double(json["h"])
            let width = explicitWidth ?? 72
            let height = explicitHeight ?? 40
            if explicitWidth == nil && explicitHeight == nil {
                action.rect = RectD(x: x - width / 2, y: y - height / 2, width: width, height: height)
            } else {
                action.rect = RectD(x: x, y: y, width: width, height: height)
            }
            if action.normalized == false {
                action.normalized = bool(json["normalized"]) ?? (x >= 0 && x <= 1 && y >= 0 && y <= 1 && width <= 1 && height <= 1)
            }
        }

        if action.elementIndex == nil && action.rect == nil { return nil }
        if kind.isEmpty && json["found"] as? Bool == false { return nil }
        return action
    }

    private static func rect(from json: [String: Any]) -> RectD? {
        guard let x = double(json["x"]), let y = double(json["y"]) else { return nil }
        guard let width = double(json["width"]) ?? double(json["w"]),
              let height = double(json["height"]) ?? double(json["h"]) else { return nil }
        return RectD(x: x, y: y, width: width, height: height)
    }

    private static func string(_ value: Any?) -> String? {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private static func int(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }
}

enum HighlightResolver {
    static func resolveAppKitRect(_ action: HighlightAction, elements: [AXIndexedElement],
                                  capture: CaptureGeometry, screens: [ScreenGeometry]) -> RectD? {
        if let index = action.elementIndex, let element = elements.first(where: { $0.index == index }) {
            return PointerCoordinateMapper.axRectToAppKit(element.rect, screens: screens)
        }
        guard let rect = action.rect else { return nil }
        if action.normalized || isNormalized(rect) {
            return normalizedRectToAppKit(rect, capture: capture)
        }
        if looksLikeScreenshotPixels(rect, capture: capture) {
            let normalized = RectD(
                x: rect.x / max(capture.pixelWidth, 1),
                y: rect.y / max(capture.pixelHeight, 1),
                width: rect.width / max(capture.pixelWidth, 1),
                height: rect.height / max(capture.pixelHeight, 1)
            )
            return normalizedRectToAppKit(normalized, capture: capture)
        }
        return PointerCoordinateMapper.axRectToAppKit(rect, screens: screens)
    }

    static func normalizedRectToAppKit(_ rect: RectD, capture: CaptureGeometry) -> RectD {
        let union = capture.unionFrame
        let width = max(0, rect.width) * union.width
        let height = max(0, rect.height) * union.height
        let x = union.minX + rect.x * union.width
        let top = union.maxY - rect.y * union.height
        return RectD(x: x, y: top - height, width: width, height: height)
    }

    private static func isNormalized(_ rect: RectD) -> Bool {
        rect.x >= 0 && rect.y >= 0 && rect.maxX <= 1.0001 && rect.maxY <= 1.0001
            && rect.width <= 1 && rect.height <= 1
    }

    private static func looksLikeScreenshotPixels(_ rect: RectD, capture: CaptureGeometry) -> Bool {
        let union = capture.unionFrame
        let largerThanPoints = rect.maxX > union.maxX + 8 || rect.maxY > union.height + 8
            || rect.width > union.width + 8 || rect.height > union.height + 8
        let fitsPixels = rect.x >= -1 && rect.y >= -1
            && rect.maxX <= capture.pixelWidth + 2 && rect.maxY <= capture.pixelHeight + 2
        return largerThanPoints && fitsPixels && (capture.pixelWidth > union.width + 1 || capture.pixelHeight > union.height + 1)
    }
}

struct HighlightCallout: Equatable {
    var pill: RectD
    var arrowFrom: PointD
    var arrowTo: PointD
}

enum HighlightLayout {
    static let gap: Double = 10
    static let margin: Double = 8

    static func callout(target: RectD, labelWidth: Double, labelHeight: Double, screen: RectD) -> HighlightCallout {
        let pillWidth = max(labelWidth, 36)
        let pillHeight = max(labelHeight, 20)
        var pill = RectD(
            x: target.midX - pillWidth / 2,
            y: target.maxY + gap,
            width: pillWidth,
            height: pillHeight
        )
        if pill.maxY > screen.maxY - margin {
            pill.y = target.minY - gap - pillHeight
        }
        if pill.minY < screen.minY + margin {
            pill.y = target.midY - pillHeight / 2
            pill.x = target.maxX + gap
            if pill.maxX > screen.maxX - margin {
                pill.x = target.minX - gap - pillWidth
            }
        }
        pill.x = min(max(pill.x, screen.minX + margin), screen.maxX - margin - pill.width)
        pill.y = min(max(pill.y, screen.minY + margin), screen.maxY - margin - pill.height)

        let arrowFrom: PointD
        let arrowTo: PointD
        if pill.minY >= target.maxY - 0.5 {
            arrowFrom = PointD(x: pill.midX, y: pill.minY)
            arrowTo = PointD(x: target.midX, y: target.maxY)
        } else if pill.maxY <= target.minY + 0.5 {
            arrowFrom = PointD(x: pill.midX, y: pill.maxY)
            arrowTo = PointD(x: target.midX, y: target.minY)
        } else if pill.minX >= target.maxX - 0.5 {
            arrowFrom = PointD(x: pill.minX, y: pill.midY)
            arrowTo = PointD(x: target.maxX, y: target.midY)
        } else {
            arrowFrom = PointD(x: pill.maxX, y: pill.midY)
            arrowTo = PointD(x: target.minX, y: target.midY)
        }
        return HighlightCallout(pill: pill, arrowFrom: arrowFrom, arrowTo: arrowTo)
    }
}
