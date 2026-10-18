// Swift / macOS 13+: permission-free, per-instance Carbon hotkey registration on main.
import AppKit
import Carbon

final class NativeGlobalHotKey {
    enum Status: Equatable {
        case inactive
        case suspended
        case registered(keyCode: UInt16)
        case unavailableKey
        case failed(OSStatus)
    }

    private final class Context {
        weak var owner: NativeGlobalHotKey?
    }

    private let context = Context()
    private let callback: (UInt16, Bool) -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var registeredModifiers: UInt32 = 0
    private(set) var identifier = EventHotKeyID(signature: 0, id: 0)
    private(set) var registrationSerial: UInt64 = 0
    private(set) var status = Status.inactive

    init(callback: @escaping (UInt16, Bool) -> Void) {
        self.callback = callback
        context.owner = self
    }

    static func keyCodes(for shortcut: RecordingShortcut) -> Set<UInt16> {
        // NSEvent character translation enters TIS/TSM, which must stay exclusively on main.
        precondition(Thread.isMainThread, "Resolve keyboard layouts only on the main thread")
        guard !shortcut.key.isEmpty else { return [] }
        let key = shortcut.key.lowercased()
        let flags = CGEventFlags(rawValue: UInt64(shortcut.modifiers.rawValue))
        var codes = Set<UInt16>()
        for code in UInt16(0)..<UInt16(128) {
            let matches = autoreleasepool {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return false }
                event.flags = flags
                guard let native = NSEvent(cgEvent: event), native.type == .keyDown else { return false }
                return native.charactersIgnoringModifiers?.lowercased() == key
            }
            if matches { codes.insert(code) }
        }
        return codes
    }

    static func keyCode(for shortcut: RecordingShortcut) -> UInt16? {
        keyCodes(for: shortcut).min()
    }

    @discardableResult
    func register(_ shortcut: RecordingShortcut, resolvedKeyCodes: Set<UInt16>? = nil) -> Status {
        precondition(Thread.isMainThread)
        guard let code = (resolvedKeyCodes ?? Self.keyCodes(for: shortcut)).min() else {
            stop()
            status = .unavailableKey
            return status
        }
        var modifiers: UInt32 = 0
        if shortcut.modifiers.contains(.command) { modifiers |= UInt32(cmdKey) }
        if shortcut.modifiers.contains(.option) { modifiers |= UInt32(optionKey) }
        if shortcut.modifiers.contains(.control) { modifiers |= UInt32(controlKey) }
        if shortcut.modifiers.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if status == .registered(keyCode: code), registeredModifiers == modifiers { return status }
        stop()
        identifier = EventHotKeyID(signature: UInt32.random(in: 1...UInt32.max),
                                   id: UInt32.random(in: 1...UInt32.max))
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            let context = Unmanaged<Context>.fromOpaque(userData).takeUnretainedValue()
            return context.owner?.handle(event) ?? OSStatus(eventNotHandledErr)
        }, eventTypes.count, &eventTypes, Unmanaged.passUnretained(context).toOpaque(), &eventHandler)
        guard installed == noErr else {
            status = .failed(installed)
            return status
        }
        // Exclusive registration reports a collision instead of silently sharing another app's key.
        let registered = RegisterEventHotKey(UInt32(code), modifiers, identifier, GetEventDispatcherTarget(),
                                             OptionBits(kEventHotKeyExclusive), &hotKeyRef)
        guard registered == noErr else {
            stop()
            status = .failed(registered)
            return status
        }
        registeredModifiers = modifiers
        registrationSerial &+= 1
        status = .registered(keyCode: code)
        return status
    }

    @discardableResult
    func handle(_ event: EventRef) -> OSStatus {
        precondition(Thread.isMainThread)
        guard GetEventClass(event) == OSType(kEventClassKeyboard),
              case let .registered(keyCode) = status else { return OSStatus(eventNotHandledErr) }
        let kind = GetEventKind(event)
        guard kind == UInt32(kEventHotKeyPressed) || kind == UInt32(kEventHotKeyReleased) else {
            return OSStatus(eventNotHandledErr)
        }
        var received = EventHotKeyID()
        let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                      nil, MemoryLayout<EventHotKeyID>.size, nil, &received)
        guard result == noErr, received.signature == identifier.signature, received.id == identifier.id else {
            return OSStatus(eventNotHandledErr)
        }
        if CommandLine.arguments.contains("--debug-shortcut") {
            NSLog("Ghostbar shortcut native %@", kind == UInt32(kEventHotKeyPressed) ? "pressed" : "released")
        }
        callback(keyCode, kind == UInt32(kEventHotKeyPressed))
        return noErr
    }

    func stop() {
        precondition(Thread.isMainThread)
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        hotKeyRef = nil
        eventHandler = nil
        registrationSerial &+= 1
        status = .inactive
    }

    deinit {
        let hotKey = hotKeyRef
        let handler = eventHandler
        let context = context
        let cleanup = {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            if let handler { RemoveEventHandler(handler) }
            // Keep the C callback context alive until its handler is removed, even after off-main deinit.
            withExtendedLifetime(context) {}
        }
        if Thread.isMainThread { cleanup() }
        else { DispatchQueue.main.async(execute: cleanup) }
    }
}
