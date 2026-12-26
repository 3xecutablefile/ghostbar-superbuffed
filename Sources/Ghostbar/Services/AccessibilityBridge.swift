import AppKit
import ApplicationServices

struct FocusContext: Equatable {
    var appName: String
    var bundleID: String
    var selectedText: String
    var focusedRole: String
    var cursorX: Double
    var cursorY: Double
}

enum AccessibilityBridge {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func readFocusContext() -> FocusContext {
        let app = NSWorkspace.shared.frontmostApplication
        let mouse = NSEvent.mouseLocation
        var selected = ""
        var role = ""
        if let element = focusedElement() {
            selected = stringAttribute(element, kAXSelectedTextAttribute as CFString) ?? ""
            role = stringAttribute(element, kAXRoleAttribute as CFString) ?? ""
        }
        return FocusContext(
            appName: app?.localizedName ?? "",
            bundleID: app?.bundleIdentifier ?? "",
            selectedText: selected,
            focusedRole: role,
            cursorX: Double(mouse.x),
            cursorY: Double(mouse.y)
        )
    }

    static func insertText(_ text: String) -> Bool {
        guard isTrusted, !text.isEmpty, let element = focusedElement() else { return false }
        if AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success {
            return true
        }
        return false
    }

    static func replaceSelectedText(_ text: String) -> Bool {
        insertText(text)
    }

    private static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else { return nil }
        return (focused as! AXUIElement)
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: CFString) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name, &value) == .success else { return nil }
        return value as? String
    }
}

enum TextInjector {
    @discardableResult
    static func insert(_ text: String) -> TextInjectionStrategy {
        let ax = AccessibilityBridge.insertText(text)
        let strategy = TextInjection.strategy(accessibilityTrusted: AccessibilityBridge.isTrusted, axSucceeded: ax)
        if strategy == .paste { paste(text) }
        return strategy
    }

    static func paste(_ text: String) {
        let pasteboard = NSPasteboard.general
        let previous = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if let previous {
                pasteboard.clearContents()
                pasteboard.setString(previous, forType: .string)
            }
        }
    }
}
