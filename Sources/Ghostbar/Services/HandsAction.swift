import Foundation

enum HandsActionKind: String, Equatable {
    case openApp = "open_app"
    case openURL = "open_url"
    case click
    case doubleClick = "double_click"
    case rightClick = "right_click"
    case typeText = "type_text"
    case hotkey
    case pressKey = "press_key"
    case scroll
    case drag
    case wait
    case done
}

struct HandsPoint: Equatable {
    var x: Double
    var y: Double
    var normalized: Bool
}

struct HandsAction: Equatable {
    var kind: HandsActionKind
    var name: String = ""
    var url: String = ""
    var text: String = ""
    var keys: String = ""
    var summary: String = ""
    var point: HandsPoint?
    var destPoint: HandsPoint?
    var axRect: RectD?
    var dx: Double = 0
    var dy: Double = 0
    var waitMs: Int = 400
    var label: String = ""

    var statusLabel: String {
        if !label.isEmpty { return label }
        switch kind {
        case .openApp: return name.isEmpty ? "Opening app" : "Opening \(name)"
        case .openURL: return "Opening URL"
        case .click: return "Clicking"
        case .doubleClick: return "Double-clicking"
        case .rightClick: return "Right-clicking"
        case .typeText: return "Typing"
        case .hotkey, .pressKey: return keys.isEmpty ? "Pressing key" : "Pressing \(keys)"
        case .scroll: return "Scrolling"
        case .drag: return "Dragging"
        case .wait: return "Waiting"
        case .done: return summary.isEmpty ? "Done" : summary
        }
    }

    var isRisky: Bool {
        HandsRisk.isRisky(self)
    }
}

enum HandsActionParser {
    static func parse(_ raw: String) -> HandsAction? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(trimmed[start...end])
        guard let data = slice.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parse(json)
    }

    static func parse(_ json: [String: Any]) -> HandsAction? {
        let rawKind = string(json["action"]) ?? string(json["type"]) ?? string(json["kind"]) ?? ""
        guard let kind = HandsActionKind(rawValue: normalizeKind(rawKind)) else { return nil }
        var action = HandsAction(kind: kind)
        action.name = string(json["name"]) ?? string(json["app"]) ?? string(json["bundle"]) ?? ""
        action.url = string(json["url"]) ?? ""
        action.text = string(json["text"]) ?? string(json["value"]) ?? ""
        action.keys = string(json["keys"]) ?? string(json["key"]) ?? string(json["hotkey"]) ?? ""
        action.summary = string(json["summary"]) ?? string(json["message"]) ?? ""
        action.label = string(json["label"]) ?? ""
        action.dx = double(json["dx"]) ?? 0
        action.dy = double(json["dy"]) ?? 0
        if let ms = int(json["ms"]) ?? int(json["delay"]) ?? int(json["wait"]) {
            action.waitMs = min(5_000, max(50, ms))
        }
        if let element = json["element"] as? [String: Any],
           let x = double(element["x"]), let y = double(element["y"]),
           let width = double(element["width"]) ?? double(element["w"]),
           let height = double(element["height"]) ?? double(element["h"]) {
            action.axRect = RectD(x: x, y: y, width: width, height: height)
        }
        if let x = double(json["x"]), let y = double(json["y"]) {
            let normalized = bool(json["normalized"]) ?? (x >= 0 && x <= 1 && y >= 0 && y <= 1)
            action.point = HandsPoint(x: x, y: y, normalized: normalized)
        }
        if kind == .drag {
            let fromX = double(json["fromX"]) ?? double(json["from_x"]) ?? double(json["x"])
            let fromY = double(json["fromY"]) ?? double(json["from_y"]) ?? double(json["y"])
            let toX = double(json["toX"]) ?? double(json["to_x"])
            let toY = double(json["toY"]) ?? double(json["to_y"])
            if let fromX, let fromY {
                let normalized = bool(json["normalized"]) ?? (fromX >= 0 && fromX <= 1 && fromY >= 0 && fromY <= 1
                    && (toX ?? 0) >= 0 && (toX ?? 0) <= 1 && (toY ?? 0) >= 0 && (toY ?? 0) <= 1)
                action.point = HandsPoint(x: fromX, y: fromY, normalized: normalized)
            }
            if let toX, let toY {
                let normalized = action.point?.normalized
                    ?? (bool(json["normalized"]) ?? (toX >= 0 && toX <= 1 && toY >= 0 && toY <= 1))
                action.destPoint = HandsPoint(x: toX, y: toY, normalized: normalized)
            }
        }
        switch kind {
        case .openApp:
            return action.name.isEmpty ? nil : action
        case .openURL:
            return sanitizedURL(action.url) == nil ? nil : action
        case .click, .doubleClick, .rightClick, .scroll:
            return (action.point != nil || action.axRect != nil) ? action : nil
        case .drag:
            return (action.point != nil && action.destPoint != nil) ? action : nil
        case .typeText:
            return action.text.isEmpty ? nil : action
        case .hotkey, .pressKey:
            return action.keys.isEmpty ? nil : action
        case .wait, .done:
            return action
        }
    }

    static func sanitizedURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        guard scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private static func normalizeKind(_ raw: String) -> String {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch normalized {
        case "drag_and_drop", "dragdrop", "drag_drop": return "drag"
        default: return normalized
        }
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

enum HandsRisk {
    private static let needles = [
        "delete", "remove", "trash", "erase", "send", "submit", "publish",
        "purchase", "buy", "pay", "confirm purchase", "empty trash", "sign out",
        "log out", "shut down", "restart", "format"
    ]

    static func isRisky(_ action: HandsAction) -> Bool {
        let haystack = [action.label, action.summary, action.text, action.name, action.keys, action.url]
            .joined(separator: " ")
            .lowercased()
        if needles.contains(where: { haystack.contains($0) }) { return true }
        let keys = action.keys.lowercased().replacingOccurrences(of: " ", with: "")
        if action.kind == .hotkey || action.kind == .pressKey {
            if keys.contains("cmd+delete") || keys.contains("command+delete") || keys == "forwarddelete" {
                return true
            }
        }
        return false
    }
}

enum HandsKeyMap {
    static func parse(_ raw: String) -> (keyCode: UInt16, command: Bool, option: Bool, control: Bool, shift: Bool, function: Bool)? {
        let parts = raw.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .split(separator: "+")
            .map(String.init)
        guard let last = parts.last, !last.isEmpty else { return nil }
        var command = false, option = false, control = false, shift = false, function = false
        for part in parts.dropLast() {
            switch part {
            case "cmd", "command", "⌘": command = true
            case "opt", "option", "alt", "⌥": option = true
            case "ctrl", "control", "⌃": control = true
            case "shift", "⇧": shift = true
            case "fn", "function": function = true
            default: return nil
            }
        }
        guard let keyCode = keyCode(for: last) else { return nil }
        return (keyCode, command, option, control, shift, function)
    }

    static func keyCode(for name: String) -> UInt16? {
        switch name {
        case "return", "enter": return 36
        case "tab": return 48
        case "space", "spacebar": return 49
        case "delete", "backspace": return 51
        case "escape", "esc": return 53
        case "left", "leftarrow", "arrowleft": return 123
        case "right", "rightarrow", "arrowright": return 124
        case "down", "downarrow", "arrowdown": return 125
        case "up", "uparrow", "arrowup": return 126
        case "forwarddelete": return 117
        case "home": return 115
        case "end": return 119
        case "pageup": return 116
        case "pagedown": return 121
        default:
            return letterCodes[name]
        }
    }

    private static let letterCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "`": 50
    ]
}

enum HandsCursorMotion {
    static let moveSteps = 18
    static let moveDuration: Double = 0.22
    static let dragSteps = 20
    static let dragDuration: Double = 0.32
    static let dragPause: Double = 0.03
    static let abortGrace: Double = 0.08

    static func easeOut(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return 1 - (1 - x) * (1 - x)
    }

    static func interpolate(from start: PointD, to end: PointD, steps: Int) -> [PointD] {
        let count = max(steps, 1)
        return (1...count).map { index in
            let t = easeOut(Double(index) / Double(count))
            return PointD(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
        }
    }
}

