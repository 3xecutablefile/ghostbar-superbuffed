import AppKit
import ApplicationServices

// Listen-only Hold-Fn detector. Events are observed, never swallowed, so Fn combos stay with macOS.
final class FnHoldMonitor: @unchecked Sendable {
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?

    private let lock = NSLock()
    private var machine = FnHoldMachine()
    private var chordMachine = FnControlHoldMachine()
    private var mode = FnHoldMode.off
    private var trigger = FnHoldTrigger.off
    private var suspended = false
    private var debounceWork: DispatchWorkItem?
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapRunLoop: CFRunLoop?
    private var tapThread: Thread?
    private var tapStopping = false
    private var localFlags: Any?
    private var globalFlags: Any?
    private var localKeys: Any?
    private var globalKeys: Any?
    private let systemDefined = CGEventType(rawValue: 14)!
    private let functionKeyCode: Int64 = 63

    var isSuspended: Bool {
        get { lock.withLock { suspended } }
        set {
            lock.lock()
            suspended = newValue
            let stop = newValue ? abandonLocked() : nil
            lock.unlock()
            if stop == .stop {
                DispatchQueue.main.async { [weak self] in self?.onStop?() }
            }
        }
    }

    func reload() {
        let snapshot = OpenSuiteConfig.snapshot(from: .standard)
        lock.lock()
        mode = snapshot.fnHoldMode
        trigger = snapshot.fnHoldTrigger
        let enabled = mode != .off && trigger.usesHoldMonitor
        let stop = enabled ? nil : abandonLocked()
        lock.unlock()
        if stop == .stop {
            DispatchQueue.main.async { [weak self] in self?.onStop?() }
        }
    }

    func start() {
        stop()
        reload()
        if startTap() { return }
        startMonitors()
    }

    func stop() {
        stopTap()
        stopMonitors()
        lock.lock()
        let event = abandonLocked()
        lock.unlock()
        if event == .stop {
            DispatchQueue.main.async { [weak self] in self?.onStop?() }
        }
    }

    private func startTap() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        lock.lock()
        tapStopping = false
        lock.unlock()
        let thread = Thread { [weak self] in
            self?.runTap(ready: ready)
        }
        thread.name = "Ghostbar.FnHold"
        thread.qualityOfService = .userInteractive
        thread.start()
        lock.withLock { tapThread = thread }
        let started = ready.wait(timeout: .now() + 1) == .success
        lock.lock()
        let active = tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false
        lock.unlock()
        if started && active { return true }
        stopTap()
        return false
    }

    private func runTap(ready: DispatchSemaphore) {
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << systemDefined.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<FnHoldMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.handleTap(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            ready.signal()
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            ready.signal()
            return
        }
        let loop = CFRunLoopGetCurrent()!
        CFRunLoopAddSource(loop, source, .defaultMode)
        lock.lock()
        let shouldRun = !tapStopping
        if shouldRun {
            self.tap = tap
            runLoopSource = source
            tapRunLoop = loop
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        lock.unlock()
        ready.signal()
        if shouldRun { CFRunLoopRun() }
        lock.lock()
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        CFRunLoopRemoveSource(loop, source, .defaultMode)
        CFRunLoopSourceInvalidate(source)
        if let current = self.tap, CFEqual(current, tap) {
            self.tap = nil
            runLoopSource = nil
            tapRunLoop = nil
        }
        lock.unlock()
    }

    private func stopTap() {
        lock.lock()
        tapStopping = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        let loop = tapRunLoop
        lock.unlock()
        if let loop {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
            CFRunLoopWakeUp(loop)
        }
        lock.withLock { tapThread = nil }
    }

    private func startMonitors() {
        let flags: NSEvent.EventTypeMask = .flagsChanged
        let keys: NSEvent.EventTypeMask = [.keyDown, .systemDefined]
        localFlags = NSEvent.addLocalMonitorForEvents(matching: flags) { [weak self] event in
            self?.handleFlags(fnDown: event.modifierFlags.contains(.function),
                              controlDown: event.modifierFlags.contains(.control),
                              keyCode: Int64(event.keyCode))
            return event
        }
        globalFlags = NSEvent.addGlobalMonitorForEvents(matching: flags) { [weak self] event in
            self?.handleFlags(fnDown: event.modifierFlags.contains(.function),
                              controlDown: event.modifierFlags.contains(.control),
                              keyCode: Int64(event.keyCode))
        }
        localKeys = NSEvent.addLocalMonitorForEvents(matching: keys) { [weak self] event in
            self?.handleOtherKey()
            return event
        }
        globalKeys = NSEvent.addGlobalMonitorForEvents(matching: keys) { [weak self] event in
            self?.handleOtherKey()
        }
    }

    private func stopMonitors() {
        for monitor in [localFlags, globalFlags, localKeys, globalKeys] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        localFlags = nil
        globalFlags = nil
        localKeys = nil
        globalKeys = nil
    }

    private func handleTap(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = self.tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if type == .flagsChanged {
            let fnDown = event.flags.contains(.maskSecondaryFn)
            let controlDown = event.flags.contains(.maskControl)
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            handleFlags(fnDown: fnDown, controlDown: controlDown, keyCode: keyCode)
            return
        }
        if type == .keyDown || type == systemDefined {
            handleOtherKey()
        }
    }

    private func handleFlags(fnDown: Bool, controlDown: Bool, keyCode: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let enabled = mode != .off && trigger.usesHoldMonitor && !suspended
        if !enabled {
            let stop = abandonLocked()
            lock.unlock()
            emit(stop)
            return
        }
        if trigger == .fnControl {
            let wasChord = chordMachine.chordDown
            let event = chordMachine.handleFlags(fnDown: fnDown, controlDown: controlDown, at: now)
            if chordMachine.chordDown && !wasChord {
                scheduleDebounceLocked()
            }
            if !chordMachine.chordDown {
                cancelDebounceLocked()
            }
            lock.unlock()
            emit(event)
            return
        }
        if fnDown {
            if machine.fnDown {
                // Another modifier changed while Fn stayed held: treat as a combo.
                if keyCode != functionKeyCode {
                    _ = machine.handleOtherKey()
                    cancelDebounceLocked()
                }
                lock.unlock()
                return
            }
            _ = machine.handleFnDown(at: now)
            scheduleDebounceLocked()
            lock.unlock()
            return
        }
        if machine.fnDown {
            cancelDebounceLocked()
            let event = machine.handleFnUp(at: now)
            lock.unlock()
            emit(event)
            return
        }
        lock.unlock()
    }

    private func handleOtherKey() {
        lock.lock()
        let holding = trigger == .fnControl ? chordMachine.chordDown : machine.fnDown
        guard mode != .off, trigger.usesHoldMonitor, !suspended, holding else {
            lock.unlock()
            return
        }
        if trigger == .fnControl {
            _ = chordMachine.handleOtherKey()
        } else {
            _ = machine.handleOtherKey()
        }
        cancelDebounceLocked()
        lock.unlock()
    }

    private func scheduleDebounceLocked() {
        cancelDebounceLocked()
        let delay = trigger == .fnControl ? chordMachine.debounce : machine.debounce
        let work = DispatchWorkItem { [weak self] in
            self?.fireDebounce()
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fireDebounce() {
        lock.lock()
        debounceWork = nil
        guard mode != .off, trigger.usesHoldMonitor, !suspended else {
            lock.unlock()
            return
        }
        let event = trigger == .fnControl ? chordMachine.handleDebounceTimer() : machine.handleDebounceTimer()
        lock.unlock()
        emit(event)
    }

    private func cancelDebounceLocked() {
        debounceWork?.cancel()
        debounceWork = nil
    }

    private func abandonLocked() -> FnHoldEvent? {
        cancelDebounceLocked()
        let wasRecording = machine.recording || chordMachine.recording
        machine.reset()
        chordMachine.reset()
        return wasRecording ? .stop : nil
    }

    private func emit(_ event: FnHoldEvent?) {
        guard let event else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch event {
            case .start: self.onStart?()
            case .stop: self.onStop?()
            }
        }
    }
}
