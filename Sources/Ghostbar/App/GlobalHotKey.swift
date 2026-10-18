// Swift / macOS 13+: primary dedicated-thread event tap, native/global and local fallbacks.
import AppKit
import ApplicationServices
import Carbon

protocol GlobalHotKeyTap: AnyObject, Sendable {
    var isActive: Bool { get }
    func start() -> Bool
    func enable()
    func stop()
}

typealias GlobalHotKeyTapFactory = (@escaping (CGEventType, CGEvent) -> Bool, @escaping () -> Void) -> any GlobalHotKeyTap

private final class HotKeyEventTapDriver: GlobalHotKeyTap, @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchGroup()
    private let handler: (CGEventType, CGEvent) -> Bool
    private let availabilityChanged: () -> Void
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var stopping = false

    init(handler: @escaping (CGEventType, CGEvent) -> Bool, availabilityChanged: @escaping () -> Void) {
        self.handler = handler
        self.availabilityChanged = availabilityChanged
    }

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopping, let eventTap, CFMachPortIsValid(eventTap) else { return false }
        return CGEvent.tapIsEnabled(tap: eventTap)
    }

    func start() -> Bool {
        finished.enter()
        // Thread retains the driver until cleanup. The driver never retains Thread or its owner.
        let thread = Thread { [self] in
            defer { finished.leave() }
            autoreleasepool { run() }
        }
        thread.name = "Ghostbar.GlobalHotKey"
        thread.qualityOfService = .userInteractive
        thread.start()
        guard ready.wait(timeout: .now() + 1) == .success, isActive else {
            stop()
            return false
        }
        return true
    }

    func enable() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopping, let eventTap, CFMachPortIsValid(eventTap) else { return }
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    func stop() {
        lock.lock()
        stopping = true
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        let loop = runLoop
        if let loop {
            // A queued stop also works when startup has published the loop but not yet run it.
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            CFRunLoopWakeUp(loop)
        }
        lock.unlock()
        // Owner deinit can run inside the tap callback; never wait on this same worker.
        if loop.map({ CFEqual($0, CFRunLoopGetCurrent()) }) != true {
            _ = finished.wait(timeout: .now() + 0.5)
        }
    }

    private func run() {
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let driver = Unmanaged<HotKeyEventTapDriver>.fromOpaque(context).takeUnretainedValue()
                return autoreleasepool {
                    driver.lock.lock()
                    let stopped = driver.stopping
                    driver.lock.unlock()
                    return !stopped && driver.handler(type, event) ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { ready.signal(); return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            ready.signal()
            return
        }
        let loop = CFRunLoopGetCurrent()!
        CFRunLoopAddSource(loop, source, .defaultMode)
        defer {
            lock.lock()
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            CFRunLoopRemoveSource(loop, source, .defaultMode)
            CFRunLoopSourceInvalidate(source)
            eventTap = nil
            runLoopSource = nil
            runLoop = nil
            lock.unlock()
            availabilityChanged()
        }
        lock.lock()
        let shouldRun = !stopping
        if shouldRun {
            eventTap = tap
            runLoopSource = source
            runLoop = loop
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        lock.unlock()
        ready.signal()
        // This loop never depends on main-thread work, including modal Settings/menu tracking.
        if shouldRun { CFRunLoopRun() }
    }
}

// Mutable state is lock-protected; UI callbacks and AppKit monitor setup stay on main.
final class GlobalHotKey: @unchecked Sendable {
    enum Backend: String { case eventTap, native, local, suspended, stopped, resolving }

    private let stateLock = NSLock()
    private var eventTapDriver: (any GlobalHotKeyTap)?
    private var tapPrimary = false
    private let tapFactory: GlobalHotKeyTapFactory?
    private let tapAccessCheck: (() -> Bool)?
    private var nativeHotKey: NativeGlobalHotKey?
    private var nativeEnabled = false
    private var nativeState = NativeGlobalHotKey.Status.inactive
    private var nativeSerial: UInt64 = 0
    private var nativeBindingGeneration = 0
    private var nativePressedKeys = Set<UInt16>()
    private var localMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var inputSourceObserver: NSObjectProtocol?
    private var shortcut: RecordingShortcut
    private var matchingKeyCodes = Set<UInt16>()
    private var matchingModifiers: CGEventFlags = []
    private var mappingRevision = 0
    private var resolvedMappingRevision: Int? = 0
    private var mappingResolutionQueued = false
    private var swallowedKeys = Set<Int64>()
    private var generation = 0
    private var lifecycleGeneration = 0
    private var tapResetGeneration = 0
    private var suspended = false
    private var stopped = false
    private let callback: () -> Void
    private var availabilityChange: (() -> Void)?

    var onAvailabilityChange: (() -> Void)? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return availabilityChange
        }
        set {
            stateLock.lock()
            availabilityChange = newValue
            stateLock.unlock()
        }
    }

    var isSuspended: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return suspended
        }
        set {
            stateLock.lock()
            let changed = suspended != newValue
            if newValue && !suspended { generation += 1 }
            suspended = newValue
            let updateNative = changed && nativeEnabled
            stateLock.unlock()
            if updateNative { refreshNativeRegistration() }
        }
    }

    var nativeStatus: NativeGlobalHotKey.Status {
        stateLock.lock()
        defer { stateLock.unlock() }
        return nativeState
    }

    var nativeRegistrationError: OSStatus? {
        if case let .failed(error) = nativeStatus { return error }
        return nil
    }

    var isNativeActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if case .registered = nativeState {
            return !tapPrimary && nativeBindingGeneration == generation && !suspended && !stopped
        }
        return false
    }

    var isGlobalAvailable: Bool { isNativeActive || isActive }

    var configuredShortcut: RecordingShortcut {
        stateLock.lock()
        defer { stateLock.unlock() }
        return shortcut
    }

    var activeBackend: Backend {
        let enabledTap = isActive
        stateLock.lock()
        defer { stateLock.unlock() }
        if stopped { return .stopped }
        if suspended { return .suspended }
        if resolvedMappingRevision != mappingRevision { return .resolving }
        if tapPrimary && enabledTap { return .eventTap }
        if !tapPrimary, case .registered = nativeState, nativeBindingGeneration == generation { return .native }
        return .local
    }

    var isBindingReady: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !stopped && resolvedMappingRevision == mappingRevision
    }

    var isActive: Bool {
        stateLock.lock()
        let driver = eventTapDriver
        stateLock.unlock()
        return driver?.isActive == true
    }

    init(shortcut: RecordingShortcut = .toggle, automaticallyStart: Bool = true,
          tapFactory: GlobalHotKeyTapFactory? = nil, tapAccessCheck: (() -> Bool)? = nil,
          callback: @escaping () -> Void) {
        precondition(Thread.isMainThread, "Initialize shortcut layout state on the main thread")
        self.shortcut = shortcut
        self.callback = callback
        self.tapFactory = tapFactory
        self.tapAccessCheck = tapAccessCheck
        matchingKeyCodes = NativeGlobalHotKey.keyCodes(for: shortcut)
        matchingModifiers = Self.modifiers(for: shortcut)
        guard automaticallyStart else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, let cgEvent = event.cgEvent else { return event }
            return self.handle(type: cgEvent.type, event: cgEvent) ? nil : event
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.retry() }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.retry() }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in self?.inputSourceChanged() }
        start(requestAccess: false)
    }

    func register(_ shortcut: RecordingShortcut) {
        stateLock.lock()
        self.shortcut = shortcut
        generation += 1
        mappingRevision += 1
        resolvedMappingRevision = nil
        matchingKeyCodes.removeAll()
        stateLock.unlock()
        // Keep consumed key-downs until their key-ups, even when the binding changes.
        if Thread.isMainThread { resolveBinding() }
        else { queueBindingResolution() }
    }

    private static func modifiers(for shortcut: RecordingShortcut) -> CGEventFlags {
        CGEventFlags(rawValue: UInt64(shortcut.modifiers.intersection([.command, .option, .control, .shift]).rawValue))
    }

    private func queueBindingResolution() {
        stateLock.lock()
        guard !stopped, !mappingResolutionQueued, resolvedMappingRevision != mappingRevision else {
            stateLock.unlock()
            return
        }
        mappingResolutionQueued = true
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.resolveBinding() }
    }

    private func resolveBinding() {
        precondition(Thread.isMainThread)
        stateLock.lock()
        mappingResolutionQueued = false
        guard !stopped, resolvedMappingRevision != mappingRevision else { stateLock.unlock(); return }
        let binding = shortcut
        let revision = mappingRevision
        stateLock.unlock()
        let keyCodes = NativeGlobalHotKey.keyCodes(for: binding)
        let modifiers = Self.modifiers(for: binding)
        stateLock.lock()
        guard !stopped, mappingRevision == revision else {
            stateLock.unlock()
            queueBindingResolution()
            return
        }
        matchingKeyCodes = keyCodes
        matchingModifiers = modifiers
        resolvedMappingRevision = revision
        let updateNative = nativeEnabled
        stateLock.unlock()
        if updateNative { refreshNativeRegistration() }
    }

    /// Starts only the permission-free native route; useful when no event tap is desired.
    func startNative() {
        precondition(Thread.isMainThread)
        stateLock.lock()
        lifecycleGeneration += 1
        stopped = false
        nativeEnabled = true
        let driver = eventTapDriver
        eventTapDriver = nil
        stateLock.unlock()
        driver?.stop()
        refreshNativeRegistration()
    }

    private func refreshNativeRegistration() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refreshNativeRegistration() }
            return
        }
        let enabledTap = isActive
        stateLock.lock()
        guard nativeEnabled, !stopped else { stateLock.unlock(); return }
        guard resolvedMappingRevision == mappingRevision else {
            stateLock.unlock()
            resolveBinding()
            return
        }
        if tapPrimary != enabledTap {
            tapPrimary = enabledTap
            generation += 1
            nativePressedKeys.removeAll()
        }
        let binding = shortcut
        let keyCodes = matchingKeyCodes
        let bindingGeneration = generation
        let isSuspended = suspended
        let native = nativeHotKey ?? NativeGlobalHotKey { [weak self] keyCode, down in
            self?.handleNative(keyCode: keyCode, down: down)
        }
        nativeHotKey = native
        stateLock.unlock()
        let status: NativeGlobalHotKey.Status
        if isSuspended || enabledTap {
            native.stop()
            status = isSuspended ? .suspended : .inactive
        } else {
            status = native.register(binding, resolvedKeyCodes: keyCodes)
        }
        stateLock.lock()
        let current = generation == bindingGeneration && !stopped && nativeEnabled && nativeHotKey === native
        if current {
            let changedRegistration = nativeSerial != native.registrationSerial || nativeState != status
            if changedRegistration { nativePressedKeys.removeAll() }
            if case .registered = status {
                if changedRegistration || nativeBindingGeneration != bindingGeneration { tapResetGeneration += 1 }
            }
            nativeSerial = native.registrationSerial
            nativeState = status
            nativeBindingGeneration = bindingGeneration
        } else if nativeHotKey === native {
            nativeState = .inactive
            nativePressedKeys.removeAll()
        }
        stateLock.unlock()
        if !current {
            native.stop()
            DispatchQueue.main.async { [weak self] in self?.refreshNativeRegistration() }
        }
        if CommandLine.arguments.contains("--debug-shortcut") {
            NSLog("Ghostbar shortcut %@ backend=%@ tapEnabled=%@ native=%@", configuredShortcut.displayString,
                  activeBackend.rawValue, String(isActive), String(describing: nativeStatus))
        }
        onAvailabilityChange?()
    }

    private func inputSourceChanged() {
        stateLock.lock()
        generation += 1
        mappingRevision += 1
        resolvedMappingRevision = nil
        matchingKeyCodes.removeAll()
        stateLock.unlock()
        resolveBinding()
    }

    func start(requestAccess: Bool = false) {
        guard Thread.isMainThread else {
            stateLock.lock()
            let scheduledLifecycle = lifecycleGeneration
            stateLock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                let valid = self.lifecycleGeneration == scheduledLifecycle
                self.stateLock.unlock()
                if valid { self.start(requestAccess: requestAccess) }
            }
            return
        }
        stateLock.lock()
        lifecycleGeneration += 1
        let startingLifecycle = lifecycleGeneration
        let existing = eventTapDriver
        stopped = false
        nativeEnabled = true
        stateLock.unlock()
        let trusted = hasTapAccess(requestAccess: requestAccess)
        stateLock.lock()
        let stillStarting = lifecycleGeneration == startingLifecycle
        stateLock.unlock()
        guard stillStarting else { return }
        guard trusted else {
            existing?.stop()
            stateLock.lock()
            if lifecycleGeneration == startingLifecycle { eventTapDriver = nil }
            stateLock.unlock()
            refreshNativeRegistration()
            return
        }
        existing?.enable()
        if existing?.isActive == true {
            stateLock.lock()
            let stillCurrent = lifecycleGeneration == startingLifecycle
            stateLock.unlock()
            if !stillCurrent { existing?.stop() }
            refreshNativeRegistration()
            return
        }
        existing?.stop()
        stateLock.lock()
        guard lifecycleGeneration == startingLifecycle else { stateLock.unlock(); return }
        eventTapDriver = nil
        stateLock.unlock()
        refreshNativeRegistration()
        stateLock.lock()
        let canCreate = lifecycleGeneration == startingLifecycle && !stopped
        stateLock.unlock()
        guard canCreate else { return }
        let handler: (CGEventType, CGEvent) -> Bool = { [weak self] type, event in
            self?.handle(type: type, event: event) ?? false
        }
        let changed: () -> Void = { [weak self] in self?.tapAvailabilityChanged() }
        let driver = tapFactory?(handler, changed) ?? HotKeyEventTapDriver(handler: handler, availabilityChanged: changed)
        let started = driver.start()
        let enabled = driver.isActive
        stateLock.lock()
        let keepDriver = started && enabled && lifecycleGeneration == startingLifecycle && !stopped
        if keepDriver {
            stopped = false
            eventTapDriver = driver
        }
        stateLock.unlock()
        if !keepDriver { driver.stop() }
        refreshNativeRegistration()
    }

    private func hasTapAccess(requestAccess: Bool = false) -> Bool {
        precondition(Thread.isMainThread)
        // Injected drivers/access checks exercise lifecycle policy without a system event tap.
        if let tapAccessCheck { return tapAccessCheck() }
        if tapFactory != nil { return true }
        return requestAccess
            ? AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            : AXIsProcessTrusted()
    }

    private func tapAvailabilityChanged() {
        // Carbon registration and permission-dependent backend changes are main-thread work.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            guard !self.stopped else { self.stateLock.unlock(); return }
            let driver = self.eventTapDriver
            self.stateLock.unlock()
            if let driver, !self.hasTapAccess() {
                self.stateLock.lock()
                let remove = !self.stopped && self.eventTapDriver === driver
                if remove { self.eventTapDriver = nil }
                self.stateLock.unlock()
                if remove { driver.stop() }
            }
            self.refreshNativeRegistration()
        }
    }

    private func retry() {
        stateLock.lock()
        let shouldRetry = !stopped
        stateLock.unlock()
        if shouldRetry { start() }
    }

    /// Returns true only for the configured shortcut's consumed key-down/key-up pair.
    @discardableResult
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.lock()
            swallowedKeys.removeAll()
            tapResetGeneration += 1
            let driver = eventTapDriver
            stateLock.unlock()
            driver?.enable()
            tapAvailabilityChanged()
            return false
        }
        guard type == .keyDown || type == .keyUp else { return false }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let modifiers = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
        let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        stateLock.lock()
        if type == .keyUp {
            let consumed = swallowedKeys.remove(keyCode) != nil
            stateLock.unlock()
            return consumed
        }
        if swallowedKeys.contains(keyCode) {
            stateLock.unlock()
            return true
        }
        // Native reserves this combination only while no verified primary tap is available.
        if !tapPrimary, case let .registered(nativeKeyCode) = nativeState,
           Int64(nativeKeyCode) == keyCode, nativeBindingGeneration == generation {
            stateLock.unlock()
            return false
        }
        // No NSEvent/TIS access is permitted here: this runs on the tap's dedicated thread.
        guard !suspended, !stopped, resolvedMappingRevision == mappingRevision, !repeating,
              let virtualKey = UInt16(exactly: keyCode), matchingKeyCodes.contains(virtualKey),
              modifiers == matchingModifiers else { stateLock.unlock(); return false }
        let scheduledGeneration = generation
        let scheduledTapReset = tapResetGeneration
        swallowedKeys.insert(keyCode)
        stateLock.unlock()
        queueCallback(generation: scheduledGeneration, tapReset: scheduledTapReset)
        return true
    }

    @discardableResult
    func handleNative(keyCode: UInt16, down: Bool) -> Bool {
        stateLock.lock()
        guard !tapPrimary, case let .registered(registeredKeyCode) = nativeState,
              registeredKeyCode == keyCode, nativeBindingGeneration == generation,
              !suspended, !stopped else {
            stateLock.unlock()
            return false
        }
        if !down {
            let wasPressed = nativePressedKeys.remove(keyCode) != nil
            stateLock.unlock()
            return wasPressed
        }
        guard nativePressedKeys.insert(keyCode).inserted else { stateLock.unlock(); return true }
        let scheduledGeneration = generation
        stateLock.unlock()
        queueCallback(generation: scheduledGeneration)
        return true
    }

    private func queueCallback(generation scheduledGeneration: Int, tapReset: Int? = nil) {
        // Never construct/show WebKit or run an animation inside the event-tap callback.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let valid = self.generation == scheduledGeneration && !self.suspended && !self.stopped
                && (tapReset == nil || tapReset == self.tapResetGeneration)
            self.stateLock.unlock()
            if CommandLine.arguments.contains("--debug-shortcut") {
                NSLog("Ghostbar shortcut dispatch valid=%@ modal=%@", String(valid), String(NSApp?.modalWindow != nil))
            }
            guard valid, NSApp?.modalWindow == nil else { return }
            self.callback()
        }
    }

    func stop() {
        stateLock.lock()
        generation += 1
        lifecycleGeneration += 1
        stopped = true
        matchingKeyCodes.removeAll()
        resolvedMappingRevision = nil
        mappingResolutionQueued = false
        let driver = eventTapDriver
        eventTapDriver = nil
        tapPrimary = false
        let native = nativeHotKey
        nativeHotKey = nil
        nativeEnabled = false
        nativeState = .inactive
        nativePressedKeys.removeAll()
        swallowedKeys.removeAll()
        let monitor = localMonitor
        localMonitor = nil
        let activation = activationObserver
        activationObserver = nil
        let wake = wakeObserver
        wakeObserver = nil
        let inputSource = inputSourceObserver
        inputSourceObserver = nil
        stateLock.unlock()
        driver?.stop()
        let removeObservers = {
            native?.stop()
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let activation { NotificationCenter.default.removeObserver(activation) }
            if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
            if let inputSource { DistributedNotificationCenter.default().removeObserver(inputSource) }
        }
        if Thread.isMainThread { removeObservers() }
        else { DispatchQueue.main.async(execute: removeObservers) }
    }

    deinit { stop() }
}
