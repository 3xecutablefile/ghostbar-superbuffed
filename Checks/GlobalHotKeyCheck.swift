// Swift / macOS 13+: app-local events; no system keyboard posting or Accessibility prompt.
// Run Checks/run.sh, or .build/checks/global-hotkey --event-tap for trusted-host lifecycle checks.
import AppKit
import ApplicationServices
import Carbon

private struct HotKeyCheckError: LocalizedError {
    let message: String
    var errorDescription: String? { "CHECK FAILED: " + message }
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw HotKeyCheckError(message: message) }
}

private final class ConcurrentCheckResults: @unchecked Sendable {
    private let lock = NSLock()
    private var failures = [String]()

    func run(_ work: () throws -> Void) {
        do { try work() }
        catch {
            lock.lock()
            failures.append(error.localizedDescription)
            lock.unlock()
        }
    }

    func verify() throws {
        lock.lock()
        defer { lock.unlock() }
        try require(failures.isEmpty, failures.joined(separator: "; "))
    }
}

private final class FixtureEventTap: GlobalHotKeyTap, @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var canEnable = true
    private let canStart: Bool
    private let onStart: (() -> Void)?
    private let handler: (CGEventType, CGEvent) -> Bool
    private let changed: () -> Void

    init(canStart: Bool = true, onStart: (() -> Void)? = nil,
         handler: @escaping (CGEventType, CGEvent) -> Bool, changed: @escaping () -> Void) {
        self.canStart = canStart
        self.onStart = onStart
        self.handler = handler
        self.changed = changed
    }

    var isActive: Bool { lock.withLock { active } }

    func start() -> Bool {
        onStart?()
        return lock.withLock { active = canStart; return active }
    }

    func enable() { lock.withLock { active = canEnable && canStart } }

    func stop() {
        let wasActive = lock.withLock { let previous = active; active = false; return previous }
        if wasActive { changed() }
    }

    func disable(recoverable: Bool) {
        lock.withLock { active = false; canEnable = recoverable }
    }

    func notifyAvailability() { changed() }

    func deliver(_ type: CGEventType, _ event: CGEvent) -> Bool { handler(type, event) }
}

private struct KeyboardFixture {
    let keyCode: CGKeyCode
    let key: String
    static let flags: CGEventFlags = [.maskCommand, .maskAlternate]

    var shortcut: RecordingShortcut {
        RecordingShortcut(modifiers: [.command, .option], key: key)
    }

    func event(down: Bool = true, flags: CGEventFlags = Self.flags,
               repeating: Bool = false) throws -> CGEvent {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) else {
            throw HotKeyCheckError(message: "Could not construct keyboard event")
        }
        // Explicit flags/repeat remove dependencies on the physical keyboard's current state.
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
        return event
    }

    static func currentLayout() throws -> (KeyboardFixture, KeyboardFixture) {
        precondition(Thread.isMainThread, "Fixture layout translation must remain on main")
        var fixtures = [KeyboardFixture]()
        // These are physical letter positions, not an assumption that keycode 46 means "m".
        for code: CGKeyCode in [46, 45, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13,
                                14, 15, 16, 17, 31, 32, 34, 35, 37, 38, 40] {
            let candidate = KeyboardFixture(keyCode: code, key: "")
            let event = try candidate.event()
            guard let native = NSEvent(cgEvent: event),
                  let characters = native.charactersIgnoringModifiers?.lowercased(),
                  !characters.isEmpty, characters.allSatisfy({ $0.isLetter }),
                  !fixtures.contains(where: { $0.key == characters }) else { continue }
            try require(native.keyCode == code, "NSEvent must preserve the physical keycode")
            try require(native.modifierFlags.intersection([.command, .option, .control, .shift])
                        == [.command, .option], "NSEvent must preserve shortcut modifiers")
            fixtures.append(KeyboardFixture(keyCode: code, key: characters))
            if fixtures.count == 2 { return (fixtures[0], fixtures[1]) }
        }
        throw HotKeyCheckError(message: "Current keyboard layout did not produce two distinct letter keys")
    }
}

@main
struct GlobalHotKeyCheck {
    @MainActor static func main() async {
        do {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            let (key, other) = try KeyboardFixture.currentLayout()
            try await checkConsumedPairs(key, other)
            try await checkPassThrough(key, other)
            try await checkLayoutCharacters(key, other)
            try await checkBindingChanges(key, other)
            try await checkSuspension(key)
            try await checkSuspensionRace(key)
            try await checkDisabledNotifications(key)
            try await checkIndependentLifetimes(key, other)
            try await checkStop(key)
            try await checkBackgroundMatching(key)
            try await checkAsynchronousBindingResolution(key, other)
            try await checkConcurrentReconfiguration(key, other)
            try await checkMainThreadLayoutWhileMatching(key, other)
            try checkNativeRegistration(key, other)
            try await checkNativeRouting(key, other)
            try await checkNativeConflictFallback(key)
            try await checkBackendTransitions(key)
            print("PASS global shortcut: pairs, repeats, pass-through, cached main-thread layout, async rebinding, suspension/race, reset, ownership, stop, concurrency")
            if CommandLine.arguments.contains("--event-tap") {
                try await checkEventTap(key)
            } else {
                print("SKIP event-tap integration: opt in with --event-tap; no permission requested or keyboard events posted")
            }
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    // A FIFO main-queue sentinel proves earlier queued callbacks ran, without arbitrary sleeps.
    @MainActor private static func drainCallbacks() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor private static func checkConsumedPairs(_ key: KeyboardFixture,
                                                     _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        try require(!hotKey.isActive, "automaticallyStart:false must leave the event tap inactive")
        let down = try key.event()
        let repeated = try key.event(repeating: true)
        let up = try key.event(down: false, flags: [])
        try require(hotKey.handle(type: .keyDown, event: down), "Matching down must be consumed")
        try require(callbacks == 0, "Callback must not execute inside the event handler")
        for _ in 0..<4 {
            try require(hotKey.handle(type: .keyDown, event: repeated), "Held-key repeats must remain consumed")
        }
        try require(hotKey.handle(type: .keyDown, event: down), "Duplicate down must remain consumed")
        let otherUp = try other.event(down: false)
        try require(!hotKey.handle(type: .keyUp, event: otherUp), "An unrelated release must pass through")
        await drainCallbacks()
        try require(callbacks == 1, "A held key must schedule exactly one callback")
        try require(hotKey.handle(type: .keyUp, event: up), "Matching release must be consumed after modifiers are released")
        try require(!hotKey.handle(type: .keyUp, event: up), "A duplicate release must pass through")
        try require(!hotKey.handle(type: .keyDown, event: repeated), "An orphan autorepeat must not start a shortcut")
        try require(hotKey.handle(type: .keyDown, event: down), "A fresh press after release must trigger again")
        try require(hotKey.handle(type: .keyUp, event: up), "A quick down/up pair must remain consumed")
        await drainCallbacks()
        try require(callbacks == 2, "A release before dispatch must not cancel a valid callback")
    }

    @MainActor private static func checkPassThrough(_ key: KeyboardFixture,
                                                   _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let mismatches: [(String, KeyboardFixture, CGEventFlags)] = [
            ("wrong key", other, KeyboardFixture.flags),
            ("extra Shift", key, [.maskCommand, .maskAlternate, .maskShift]),
            ("extra Control", key, [.maskCommand, .maskAlternate, .maskControl]),
            ("missing Option", key, [.maskCommand]),
            ("missing Command", key, [.maskAlternate]),
            ("unmodified shortcut key", key, []),
            ("unmodified typing", other, [])
        ]
        for (label, fixture, flags) in mismatches {
            let down = try fixture.event(flags: flags)
            let up = try fixture.event(down: false, flags: flags)
            try require(!hotKey.handle(type: .keyDown, event: down), "\(label): down must pass through")
            try require(!hotKey.handle(type: .keyUp, event: up), "\(label): release must pass through")
        }
        let modifierEvent = try key.event()
        modifierEvent.type = .flagsChanged
        try require(!hotKey.handle(type: .flagsChanged, event: modifierEvent), "Modifier changes must pass through")
        hotKey.register(RecordingShortcut(modifiers: [.command, .option], key: ""))
        let down = try key.event()
        try require(!hotKey.handle(type: .keyDown, event: down), "A modifier-only binding must not consume typing")
        await drainCallbacks()
        try require(callbacks == 0, "Pass-through events must never queue callbacks")
    }

    @MainActor private static func checkLayoutCharacters(_ key: KeyboardFixture,
                                                        _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: RecordingShortcut(modifiers: [.command, .option],
                                                              key: other.key.uppercased()),
                                  automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let wrong = try key.event()
        let matching = try other.event()
        try require(NSEvent(cgEvent: matching)?.charactersIgnoringModifiers?.lowercased() == other.key,
                    "Layout fixture must use NSEvent's actual charactersIgnoringModifiers")
        try require(!hotKey.handle(type: .keyDown, event: wrong), "Character matching must reject a different layout key")
        try require(hotKey.handle(type: .keyDown, event: matching), "Configured layout characters must match case-insensitively")
        let release = try other.event(down: false)
        try require(hotKey.handle(type: .keyUp, event: release), "Layout-selected key must keep its consumed release")
        await drainCallbacks()
        try require(callbacks == 1, "Layout-selected binding must fire once")
        print("PASS NSEvent keyboard layout: keycodes \(key.keyCode)/\(other.keyCode) map to \(key.key)/\(other.key)")
    }

    @MainActor private static func checkBindingChanges(_ key: KeyboardFixture,
                                                      _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let oldDown = try key.event()
        let oldRepeat = try key.event(repeating: true)
        let oldUp = try key.event(down: false, flags: [])
        let newDown = try other.event()
        let newUp = try other.event(down: false, flags: [])
        try require(hotKey.handle(type: .keyDown, event: oldDown), "Old binding must consume its initial press")
        hotKey.register(other.shortcut)
        try require(hotKey.handle(type: .keyDown, event: oldRepeat), "Rebinding must preserve consumed repeats until release")
        try require(hotKey.handle(type: .keyDown, event: newDown), "New binding must work while the old key is held")
        try require(hotKey.handle(type: .keyUp, event: oldUp), "Rebinding must preserve the old matching release")
        try require(hotKey.handle(type: .keyUp, event: newUp), "New binding must preserve its own release")
        try require(!hotKey.handle(type: .keyDown, event: oldDown), "Released old binding must pass through")
        await drainCallbacks()
        try require(callbacks == 1, "Rebinding must invalidate the old queued callback and retain the new one")
    }

    @MainActor private static func checkSuspension(_ key: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let down = try key.event()
        let up = try key.event(down: false, flags: [])
        let repeated = try key.event(repeating: true)
        hotKey.isSuspended = true
        try require(!hotKey.handle(type: .keyDown, event: down), "Suspended shortcuts must pass through")
        try require(!hotKey.handle(type: .keyUp, event: up), "A suspended pass-through down must not steal its release")
        hotKey.isSuspended = false
        try require(hotKey.handle(type: .keyDown, event: down), "Resumed shortcut must consume a fresh press")
        hotKey.isSuspended = true
        try require(hotKey.handle(type: .keyDown, event: repeated), "Suspension must preserve already-consumed repeats")
        try require(hotKey.handle(type: .keyUp, event: up), "Suspension must preserve an already-consumed release")
        await drainCallbacks()
        try require(callbacks == 0, "Suspension must guard callbacks already queued before it began")
        hotKey.isSuspended = false
        try require(hotKey.handle(type: .keyDown, event: down), "Resume must accept the next press")
        try require(hotKey.handle(type: .keyUp, event: up), "Resumed press must consume its release")
        await drainCallbacks()
        try require(callbacks == 1, "Resume must not revive a dropped callback")
    }

    @MainActor private static func checkDisabledNotifications(_ key: KeyboardFixture) async throws {
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            var callbacks = 0
            let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
            defer { hotKey.stop() }
            let down = try key.event()
            let up = try key.event(down: false)
            let repeated = try key.event(repeating: true)
            try require(hotKey.handle(type: .keyDown, event: down), "Press before tap disable must be consumed")
            try require(!hotKey.handle(type: type, event: down), "Tap-disable notification must pass through")
            try require(!hotKey.handle(type: .keyUp, event: up), "Tap-disable notification must clear consumed key state")
            try require(!hotKey.handle(type: .keyDown, event: repeated), "Tap reset must not reactivate an orphan repeat")
            await drainCallbacks()
            try require(callbacks == 0, "Tap-disable notification must invalidate the queued callback")
            try require(hotKey.handle(type: .keyDown, event: down), "A fresh press must work after tap reset")
            try require(hotKey.handle(type: .keyUp, event: up), "Reset must retain normal down/up pairing")
            await drainCallbacks()
            try require(callbacks == 1, "Fresh press after tap reset must fire exactly once")
        }
    }

    @MainActor private static func checkSuspensionRace(_ key: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let down = try key.event()
        let up = try key.event(down: false)
        try require(hotKey.handle(type: .keyDown, event: down), "Suspension-race fixture must queue a callback")
        hotKey.isSuspended = true
        hotKey.isSuspended = false
        try require(hotKey.handle(type: .keyUp, event: up), "Transient suspension must preserve the consumed release")
        await drainCallbacks()
        try require(callbacks == 0, "Suspend/resume before dispatch must permanently invalidate the queued callback")
        try require(hotKey.handle(type: .keyDown, event: down), "A fresh press must work after transient suspension")
        try require(hotKey.handle(type: .keyUp, event: up), "Fresh press must consume its release")
        await drainCallbacks()
        try require(callbacks == 1, "Transient suspension must not disable future callbacks")
    }

    @MainActor private static func checkIndependentLifetimes(_ key: KeyboardFixture,
                                                           _ other: KeyboardFixture) async throws {
        var firstCallbacks = 0
        var secondCallbacks = 0
        var first: GlobalHotKey? = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) {
            firstCallbacks += 1
        }
        weak var weakFirst = first
        let second = GlobalHotKey(shortcut: other.shortcut, automaticallyStart: false) { secondCallbacks += 1 }
        defer { first?.stop(); second.stop() }
        let firstDown = try key.event()
        let firstUp = try key.event(down: false)
        let secondDown = try other.event()
        let secondUp = try other.event(down: false)
        try require(first!.handle(type: .keyDown, event: firstDown), "First instance must accept its own binding")
        try require(!second.handle(type: .keyDown, event: firstDown), "Second instance must not borrow the first binding")
        try require(!second.handle(type: .keyUp, event: firstUp), "Instances must not share consumed-key state")
        try require(second.handle(type: .keyDown, event: secondDown), "Second instance must accept its own binding")
        try require(first!.handle(type: .keyUp, event: firstUp), "First instance must own its release")
        try require(second.handle(type: .keyUp, event: secondUp), "Second instance must own its release")
        await drainCallbacks()
        try require(firstCallbacks == 1 && secondCallbacks == 1, "Instances must retain separate callbacks")

        try require(first!.handle(type: .keyDown, event: firstDown), "First instance must queue a second press")
        try require(second.handle(type: .keyDown, event: secondDown), "Second instance must queue a second press")
        first = nil
        try require(weakFirst == nil, "Pending callbacks must not retain the hotkey instance")
        await drainCallbacks()
        try require(firstCallbacks == 1, "Deallocation must discard that instance's pending callback")
        try require(secondCallbacks == 2, "Deallocation must not cancel another instance's callback")
        try require(second.handle(type: .keyUp, event: secondUp), "Surviving instance must keep its release state")
    }

    @MainActor private static func checkStop(_ key: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        let down = try key.event()
        let up = try key.event(down: false)
        try require(hotKey.handle(type: .keyDown, event: down), "Stop fixture must have a pending callback")
        hotKey.stop()
        hotKey.stop()
        try require(!hotKey.isActive, "Repeated stop must leave the event tap inactive")
        try require(!hotKey.handle(type: .keyUp, event: up), "Stop must discard consumed-key state")
        try require(!hotKey.handle(type: .keyDown, event: down), "Stopped instances must reject late in-flight events")
        await drainCallbacks()
        try require(callbacks == 0, "Stop must invalidate pending callbacks even while the object stays alive")
    }

    @MainActor private static func checkBackgroundMatching(_ key: KeyboardFixture) async throws {
        var callbacks = 0
        var callbacksOnMain = true
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) {
            callbacks += 1
            callbacksOnMain = callbacksOnMain && Thread.isMainThread
        }
        defer { hotKey.stop() }
        try require(hotKey.isBindingReady, "Initialization must synchronously prime layout matching on main")
        let results = ConcurrentCheckResults()
        let group = DispatchGroup()
        for _ in 0..<16 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                results.run {
                    let down = try key.event()
                    try require(!Thread.isMainThread, "Matching fixture must execute off main")
                    try require(hotKey.handle(type: .keyDown, event: down), "Concurrent duplicate downs must be consumed")
                }
            }
        }
        // Deliberately block main: matching and locks must never dispatch synchronously to it.
        try require(group.wait(timeout: .now() + 3) == .success, "Background matching must finish while main is blocked")
        try results.verify()
        try require(callbacks == 0, "Background matching must queue UI actions until main is available")
        let up = try key.event(down: false)
        try require(hotKey.handle(type: .keyUp, event: up), "Concurrent downs must share one consumed release")
        await drainCallbacks()
        try require(callbacks == 1 && callbacksOnMain, "Concurrent duplicate downs must dispatch exactly once, on main")

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            results.run {
                let down = try key.event()
                try require(hotKey.handle(type: .keyDown, event: down), "Background stop fixture must queue a press")
                hotKey.stop()
                try require(!hotKey.handle(type: .keyDown, event: down), "Background stop must reject subsequent events")
            }
        }
        try require(group.wait(timeout: .now() + 3) == .success, "Background stop must not wait for main cleanup")
        try results.verify()
        await drainCallbacks()
        try require(callbacks == 1, "Background stop must cancel its queued callback")
    }

    @MainActor private static func checkConcurrentReconfiguration(_ key: KeyboardFixture,
                                                                _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let results = ConcurrentCheckResults()
        let group = DispatchGroup()
        for fixture in [key, other] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                results.run {
                    for _ in 0..<500 {
                        let down = try fixture.event()
                        let up = try fixture.event(down: false, flags: [])
                        let consumed = hotKey.handle(type: .keyDown, event: down)
                        try require(hotKey.handle(type: .keyUp, event: up) == consumed,
                                    "Concurrent binding/suspension changes must preserve each physical key's pair")
                    }
                }
            }
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            for index in 0..<500 {
                hotKey.register(index.isMultiple(of: 2) ? key.shortcut : other.shortcut)
                hotKey.isSuspended = true
                hotKey.isSuspended = false
                _ = hotKey.isActive
            }
        }
        try require(group.wait(timeout: .now() + 5) == .success, "Concurrent matching/reconfiguration must complete without deadlock")
        try results.verify()
        hotKey.isSuspended = true
        await drainCallbacks()
        try require(hotKey.isBindingReady, "Coalesced background rebinds must resolve their final mapping on main")
        try require(callbacks == 0, "Final suspension must invalidate all callbacks queued during contention")
        hotKey.register(key.shortcut)
        hotKey.isSuspended = false
        let down = try key.event()
        let up = try key.event(down: false)
        try require(hotKey.handle(type: .keyDown, event: down), "Binding must remain usable after contention")
        try require(hotKey.handle(type: .keyUp, event: up), "No stale consumed keys may remain after contention")
        await drainCallbacks()
        try require(callbacks == 1, "Contention must not lose or duplicate the next callback")
    }

    @MainActor private static func checkAsynchronousBindingResolution(_ key: KeyboardFixture,
                                                                    _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let initial = try key.event()
        try require(hotKey.handle(type: .keyDown, event: initial), "Async-rebind fixture must have a consumed press")
        let results = ConcurrentCheckResults()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            results.run {
                hotKey.register(other.shortcut)
                hotKey.register(key.shortcut)
                hotKey.register(other.shortcut)
                try require(!hotKey.isBindingReady, "Background rebind must immediately invalidate stale layout matching")
                let repeated = try key.event(repeating: true)
                let release = try key.event(down: false, flags: [])
                try require(hotKey.handle(type: .keyDown, event: repeated), "Pending resolution must preserve already-consumed repeats")
                try require(hotKey.handle(type: .keyUp, event: release), "Pending resolution must preserve the old consumed release")
                for fixture in [key, other] {
                    let down = try fixture.event()
                    try require(!hotKey.handle(type: .keyDown, event: down), "Fresh presses must pass through until main resolves the mapping")
                }
            }
        }
        try require(group.wait(timeout: .now() + 3) == .success, "Background rebind must not wait for the blocked main thread")
        try results.verify()
        await drainCallbacks()
        try require(hotKey.isBindingReady && callbacks == 0, "Only the latest queued binding may become ready; the old action must stay canceled")
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            results.run {
                let oldDown = try key.event()
                let newDown = try other.event()
                let newUp = try other.event(down: false)
                try require(!hotKey.handle(type: .keyDown, event: oldDown), "Cached matching must reject the old layout key")
                try require(hotKey.handle(type: .keyDown, event: newDown), "Worker must use the newly resolved keycode cache")
                try require(hotKey.handle(type: .keyUp, event: newUp), "Cached worker matching must keep down/up pairing")
            }
        }
        try require(group.wait(timeout: .now() + 3) == .success, "Ready cached matching must finish while main remains blocked")
        try results.verify()
        await drainCallbacks()
        try require(callbacks == 1, "Async rebind must produce exactly one action from its new binding")
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            hotKey.register(key.shortcut)
            hotKey.stop()
            group.leave()
        }
        try require(group.wait(timeout: .now() + 3) == .success, "Stop must not wait for queued layout resolution")
        await drainCallbacks()
        try require(!hotKey.isBindingReady && !hotKey.handle(type: .keyDown, event: initial),
                    "A queued layout resolution must not revive a stopped instance")
    }

    @MainActor private static func checkMainThreadLayoutWhileMatching(_ key: KeyboardFixture,
                                                                    _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        let results = ConcurrentCheckResults()
        let group = DispatchGroup()
        let begin = DispatchSemaphore(value: 0)
        let iterations = 500
        for (fixture, expected) in [(key, true), (other, false)] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                begin.wait()
                results.run {
                    for _ in 0..<iterations {
                        let down = try fixture.event()
                        let up = try fixture.event(down: false)
                        try require(hotKey.handle(type: .keyDown, event: down) == expected,
                                    "Worker keycode matching must remain independent of main-thread TIS activity")
                        try require(hotKey.handle(type: .keyUp, event: up) == expected,
                                    "Concurrent main-thread layout translation must not corrupt consumed releases")
                    }
                }
            }
        }
        begin.signal()
        begin.signal()
        // Reproduces the old TIS contention shape, with all character translation now on main.
        for index in 0..<20 {
            let fixture = index.isMultiple(of: 2) ? key : other
            try require(NativeGlobalHotKey.keyCodes(for: fixture.shortcut).contains(fixture.keyCode),
                        "Main-thread resolver must preserve the observed NSEvent layout mapping")
        }
        try require(group.wait(timeout: .now() + 5) == .success, "Cached workers must finish while main resolves keyboard layouts")
        try results.verify()
        await drainCallbacks()
        try require(callbacks == iterations, "Main-thread TIS activity must not lose or duplicate cached worker actions")
    }

    private static func nativeShortcut(_ fixture: KeyboardFixture) -> RecordingShortcut {
        // Temporary test binding deliberately differs from both shipped defaults and saved preferences.
        RecordingShortcut(modifiers: [.control, .option, .command, .shift], key: fixture.key)
    }

    @MainActor private static func nativeEvent(_ identifier: EventHotKeyID, down: Bool) throws -> EventRef {
        var event: EventRef?
        let result = CreateEvent(nil, OSType(kEventClassKeyboard),
                                 UInt32(down ? kEventHotKeyPressed : kEventHotKeyReleased),
                                 GetCurrentEventTime(), 0, &event)
        guard result == noErr, let event else { throw HotKeyCheckError(message: "Could not create in-memory native notification") }
        var identifier = identifier
        let parameter = SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                          MemoryLayout<EventHotKeyID>.size, &identifier)
        guard parameter == noErr else {
            ReleaseEvent(event)
            throw HotKeyCheckError(message: "Could not set native notification identity")
        }
        return event
    }

    @MainActor private static func sendNative(_ identifier: EventHotKeyID, down: Bool) throws {
        let event = try nativeEvent(identifier, down: down)
        defer { ReleaseEvent(event) }
        // Dispatcher routing mirrors maintained macOS hotkey implementations; no physical posting.
        try require(SendEventToEventTarget(event, GetEventDispatcherTarget()) == noErr,
                    "Installed per-instance Carbon handler must receive its native notification")
    }

    @MainActor private static func sendQueuedNative(_ identifier: EventHotKeyID, down: Bool) throws {
        let event = try nativeEvent(identifier, down: down)
        defer { ReleaseEvent(event) }
        // This is only this process's Carbon notification queue, not the system keyboard stream.
        try require(PostEventToQueue(GetMainEventQueue(), event, Int16(kEventPriorityStandard)) == noErr,
                    "Native notification must enter the application event queue")
        let routed = try routeQueuedNative(down: down)
        try require(routed == noErr,
                    "Queued Carbon notification must reach the registered dispatcher handler")
    }

    @MainActor private static func routeQueuedNative(down: Bool) throws -> OSStatus {
        var filter = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                   eventKind: UInt32(down ? kEventHotKeyPressed : kEventHotKeyReleased))
        var received: EventRef?
        let result = ReceiveNextEvent(1, &filter, 0, true, &received)
        guard result == noErr, let received else {
            throw HotKeyCheckError(message: "Application event queue did not return its native notification")
        }
        defer { ReleaseEvent(received) }
        return SendEventToEventTarget(received, GetEventDispatcherTarget())
    }

    @MainActor private static func nativeDriver(_ hotKey: GlobalHotKey) throws -> NativeGlobalHotKey {
        guard let value = Mirror(reflecting: hotKey).children.first(where: { $0.label == "nativeHotKey" })?.value,
              let driver = Mirror(reflecting: value).children.first?.value as? NativeGlobalHotKey else {
            throw HotKeyCheckError(message: "Native driver lifetime fixture needs updating")
        }
        return driver
    }

    @MainActor private static func checkNativeRegistration(_ key: KeyboardFixture, _ other: KeyboardFixture) throws {
        let binding = nativeShortcut(key)
        guard let code = NativeGlobalHotKey.keyCode(for: binding),
              let otherCode = NativeGlobalHotKey.keyCode(for: nativeShortcut(other)) else {
            throw HotKeyCheckError(message: "Native resolver must find the current NSEvent layout keys")
        }
        let translated = try KeyboardFixture(keyCode: code, key: key.key).event(
            flags: [.maskCommand, .maskAlternate, .maskControl, .maskShift])
        try require(NSEvent(cgEvent: translated)?.charactersIgnoringModifiers?.lowercased() == binding.key,
                    "Native virtual keycode must map back to the configured layout character")
        var firstEvents = [Bool]()
        var secondEvents = [Bool]()
        var first: NativeGlobalHotKey? = NativeGlobalHotKey { received, down in
            if received == code { firstEvents.append(down) }
        }
        weak var weakFirst = first
        let second = NativeGlobalHotKey { received, down in
            if received == otherCode { secondEvents.append(down) }
        }
        defer { first?.stop(); second.stop() }
        let firstStatus = first!.register(binding)
        try require(firstStatus == .registered(keyCode: code), "Temporary native registration failed: \(firstStatus)")
        try require(second.register(binding) == .failed(OSStatus(eventHotKeyExistsErr)),
                    "Native registration collision must be explicit")
        try require(first!.status == .registered(keyCode: code), "A collision must not unregister the first owner")
        try require(second.register(nativeShortcut(other)) == .registered(keyCode: otherCode),
                    "A distinct native binding must register independently")
        let oldIdentifier = first!.identifier
        try sendQueuedNative(first!.identifier, down: true)
        try sendQueuedNative(second.identifier, down: true)
        try sendQueuedNative(first!.identifier, down: false)
        try sendQueuedNative(second.identifier, down: false)
        try require(firstEvents == [true, false] && secondEvents == [true, false],
                    "Native pressed/released handlers must preserve per-instance callback identity")
        first = nil
        try require(weakFirst == nil, "Carbon registration must not retain its NativeGlobalHotKey owner")
        try require(second.register(binding) == .registered(keyCode: code), "Native deinit must release its registered combination")
        let stale = try nativeEvent(oldIdentifier, down: true)
        defer { ReleaseEvent(stale) }
        try require(second.handle(stale) == OSStatus(eventNotHandledErr), "Stale native identities must not reach a new owner")
        second.stop()
        second.stop()
        try require(second.status == .inactive, "Native stop must be idempotent")
        try require(second.register(RecordingShortcut(modifiers: [.command], key: "not-a-key")) == .unavailableKey,
                    "An unresolvable layout key must have an explicit unavailable state")
        print("PASS permission-free native registration: real register/conflict, app queue + dispatcher routing, per-instance notifications, layout, teardown")
    }

    @MainActor private static func checkNativeRouting(_ key: KeyboardFixture, _ other: KeyboardFixture) async throws {
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: nativeShortcut(key), automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        hotKey.startNative()
        try require(hotKey.isNativeActive && hotKey.isGlobalAvailable && !hotKey.isActive,
                    "Native registration must provide global availability without an event tap")
        try require(hotKey.nativeRegistrationError == nil, "Successful native registration must clear any error")
        let driver = try nativeDriver(hotKey)
        guard case let .registered(code) = hotKey.nativeStatus else {
            throw HotKeyCheckError(message: "Native routing requires a registered key")
        }
        let flags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let down = try key.event(flags: flags)
        let up = try key.event(down: false, flags: [])
        try require(!hotKey.handle(type: .keyDown, event: down), "Tap must pass a natively reserved shortcut to macOS")
        try sendNative(driver.identifier, down: true)
        try sendNative(driver.identifier, down: true)
        try require(!hotKey.handleNative(keyCode: code &+ 1, down: true), "Native routing must reject a mismatched keycode")
        try require(!hotKey.handle(type: .keyUp, event: up), "Tap must pass the native route's physical release")
        try sendNative(driver.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 1, "Native autorepeat plus tap events must dispatch exactly once")

        try require(!hotKey.handle(type: .keyDown, event: down), "Native-authoritative tap down must remain pass-through")
        try require(!hotKey.handle(type: .keyUp, event: up), "Native-authoritative tap up must remain pass-through")
        await drainCallbacks()
        try require(callbacks == 1, "A raw tap pair must not race ahead of delayed native notifications")
        try sendNative(driver.identifier, down: true)
        try require(!hotKey.handle(type: .tapDisabledByTimeout, event: down), "Tap reset notification must pass through")
        try sendNative(driver.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 2, "Tap recovery must not cancel a pending native action")

        let stale = try nativeEvent(driver.identifier, down: true)
        defer { ReleaseEvent(stale) }
        try sendNative(driver.identifier, down: true)
        hotKey.isSuspended = true
        try require(hotKey.nativeStatus == .suspended && !hotKey.isGlobalAvailable,
                    "Settings suspension must unregister the native combination")
        let recorderProbe = NativeGlobalHotKey { _, _ in }
        try require(recorderProbe.register(nativeShortcut(key)) == .registered(keyCode: code),
                    "Suspension must release the native reservation so the recorder can receive the key")
        recorderProbe.stop()
        hotKey.isSuspended = false
        try require(hotKey.isNativeActive, "Resume must restore native registration")
        try require(driver.handle(stale) == OSStatus(eventNotHandledErr), "Queued events from a suspended registration must be rejected")
        await drainCallbacks()
        try require(callbacks == 2, "Suspend/resume must cancel the native action already queued on main")
        let reconfigured = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            hotKey.register(nativeShortcut(other))
            reconfigured.signal()
        }
        try require(reconfigured.wait(timeout: .now() + 3) == .success, "Native rebind must not synchronously wait for main")
        try require(!hotKey.isNativeActive, "The old native registration must not claim the newly configured binding")
        try sendNative(driver.identifier, down: true)
        try sendNative(driver.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 2, "Old native events arriving before main-thread rebind must not trigger the new binding")
        try require(hotKey.isNativeActive && driver.handle(stale) == OSStatus(eventNotHandledErr),
                    "Rebinding must reject the previous native identity")
        try sendNative(driver.identifier, down: true)
        try sendNative(driver.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 3, "The new native binding must remain usable")
        try sendNative(driver.identifier, down: true)
        let stopped = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            hotKey.stop()
            stopped.signal()
        }
        try require(stopped.wait(timeout: .now() + 3) == .success, "Native stop must schedule main cleanup without blocking its caller")
        await drainCallbacks()
        try require(callbacks == 3 && !hotKey.isGlobalAvailable && driver.status == .inactive,
                    "Stop must unregister native resources and invalidate pending callbacks")
    }

    @MainActor private static func checkNativeConflictFallback(_ key: KeyboardFixture) async throws {
        let binding = nativeShortcut(key)
        let blocker = NativeGlobalHotKey { _, _ in }
        let blockedStatus = blocker.register(binding)
        guard case .registered = blockedStatus else {
            throw HotKeyCheckError(message: "Could not register the native conflict fixture: \(blockedStatus)")
        }
        defer { blocker.stop() }
        var callbacks = 0
        let hotKey = GlobalHotKey(shortcut: binding, automaticallyStart: false) { callbacks += 1 }
        defer { hotKey.stop() }
        hotKey.startNative()
        try require(hotKey.nativeRegistrationError == OSStatus(eventHotKeyExistsErr) && !hotKey.isGlobalAvailable,
                    "Global status must report native failure rather than claiming global delivery")
        let flags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let down = try key.event(flags: flags)
        let up = try key.event(down: false)
        try require(hotKey.handle(type: .keyDown, event: down), "Native registration failure must retain event/local matching")
        try require(hotKey.handle(type: .keyUp, event: up), "Fallback must retain consumed key pairs")
        await drainCallbacks()
        try require(callbacks == 1, "Fallback must dispatch when native registration is unavailable")
        try require(hotKey.handle(type: .keyDown, event: down), "Failed-retry fixture must queue a fallback callback")
        try require(hotKey.handle(type: .keyUp, event: up), "Failed retry must retain the fallback release")
        hotKey.startNative()
        await drainCallbacks()
        try require(callbacks == 2, "An unsuccessful native retry must not cancel a working fallback action")
        try require(hotKey.handle(type: .keyDown, event: down), "Routing transition fixture must queue a fallback callback")
        try require(hotKey.handle(type: .keyUp, event: up), "Routing transition must preserve the fallback release")
        blocker.stop()
        hotKey.startNative()
        try require(hotKey.isNativeActive && hotKey.nativeRegistrationError == nil, "Retry must recover after the conflict is removed")
        let native = try nativeDriver(hotKey)
        try sendNative(native.identifier, down: true)
        try sendNative(native.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 3, "Enabling native routing must cancel a queued fallback action instead of double firing")
        print("PASS native routing: delayed-source dedup, suspension/rebinding, pending-action guards, explicit conflict and recovery")
    }

    @MainActor private static func checkBackendTransitions(_ key: KeyboardFixture) async throws {
        let binding = nativeShortcut(key)
        var trusted = false
        var startSucceeds = true
        var stopDuringStart = false
        var callbacks = 0
        var taps = [FixtureEventTap]()
        weak var owner: GlobalHotKey?
        let hotKey = GlobalHotKey(shortcut: binding, automaticallyStart: false, tapFactory: { handler, changed in
            let tap = FixtureEventTap(canStart: startSucceeds, onStart: {
                if stopDuringStart { owner?.stop() }
            }, handler: handler, changed: changed)
            taps.append(tap)
            return tap
        }, tapAccessCheck: { trusted }) { callbacks += 1 }
        owner = hotKey
        defer { hotKey.stop() }
        hotKey.start()
        try require(taps.isEmpty && hotKey.activeBackend == .native, "Denied tap access must select native without creating a tap")
        let native = try nativeDriver(hotKey)
        let stale = try nativeEvent(native.identifier, down: true)
        defer { ReleaseEvent(stale) }
        try sendQueuedNative(native.identifier, down: true)
        try require(PostEventToQueue(GetMainEventQueue(), stale, Int16(kEventPriorityStandard)) == noErr,
                    "Transition fixture must leave a native notification pending in the app queue")
        trusted = true
        hotKey.start()
        try require(hotKey.activeBackend == .eventTap && hotKey.isActive && !hotKey.isNativeActive,
                    "Verified tap startup must become primary and unregister native delivery")
        try require(native.status == .inactive && native.handle(stale) == OSStatus(eventNotHandledErr),
                    "Native events from before tap promotion must be stale")
        let staleResult = try routeQueuedNative(down: true)
        try require(staleResult == OSStatus(eventNotHandledErr),
                    "Dispatcher must reject a Carbon notification queued before native was unregistered")
        let reservationProbe = NativeGlobalHotKey { _, _ in }
        guard case .registered = reservationProbe.register(binding) else {
            throw HotKeyCheckError(message: "Primary tap did not release the native key reservation")
        }
        reservationProbe.stop()
        let flags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let down = try key.event(flags: flags)
        let repeated = try key.event(flags: flags, repeating: true)
        let up = try key.event(down: false, flags: [])
        let primary = taps.last!
        try require(primary.deliver(.keyDown, down), "Primary tap must consume its configured shortcut")
        try require(primary.deliver(.keyDown, repeated), "Primary tap must consume its repeats without another action")
        try require(primary.deliver(.keyUp, up), "Primary tap must consume the matching release")
        await drainCallbacks()
        try require(callbacks == 1, "Tap promotion must cancel the pending native action and fire exactly once")
        hotKey.isSuspended = true
        try require(hotKey.activeBackend == .suspended && !primary.deliver(.keyDown, down), "Suspension must pause primary tap matching")
        guard case .registered = reservationProbe.register(binding) else {
            throw HotKeyCheckError(message: "Suspension must leave the native combination unreserved")
        }
        reservationProbe.stop()
        hotKey.isSuspended = false
        try require(hotKey.activeBackend == .eventTap && native.status == .inactive, "Resume must retain the healthy primary tap")

        try require(primary.deliver(.keyDown, down), "Disable-recovery fixture must queue a tap action")
        primary.disable(recoverable: false)
        let recovery = DispatchSemaphore(value: 0)
        let recoveryResults = ConcurrentCheckResults()
        DispatchQueue.global(qos: .userInitiated).async {
            recoveryResults.run {
                let event = try key.event(flags: flags)
                _ = primary.deliver(.tapDisabledByTimeout, event)
            }
            recovery.signal()
        }
        try require(recovery.wait(timeout: .now() + 3) == .success, "Disabled-tap handling must not wait for main")
        try recoveryResults.verify()
        await drainCallbacks()
        try require(hotKey.activeBackend == .native && !hotKey.isActive && callbacks == 1,
                    "Failed tap recovery must restore native and discard pending tap actions")
        try sendQueuedNative(native.identifier, down: true)
        try sendQueuedNative(native.identifier, down: false)
        await drainCallbacks()
        try require(callbacks == 2, "Native fallback must dispatch after primary failure")
        hotKey.start()
        try require(hotKey.activeBackend == .eventTap && !hotKey.isNativeActive, "Retry must replace a failed tap and release native again")
        trusted = false
        taps.last!.notifyAvailability()
        await drainCallbacks()
        try require(hotKey.activeBackend == .native && !hotKey.isActive,
                    "Tap status notifications must recheck trust before keeping a primary tap")
        trusted = true
        hotKey.start()
        trusted = false
        hotKey.start()
        try require(hotKey.activeBackend == .native && !hotKey.isActive, "Revoked tap access must stop an enabled tap and restore native")
        try sendQueuedNative(native.identifier, down: true)
        try sendQueuedNative(native.identifier, down: false)
        trusted = true
        startSucceeds = false
        hotKey.start()
        await drainCallbacks()
        try require(hotKey.activeBackend == .native && callbacks == 3,
                    "Failed tap startup must preserve both native registration and its queued callback")
        startSucceeds = true
        stopDuringStart = true
        hotKey.start()
        await drainCallbacks()
        try require(hotKey.activeBackend == .stopped && !hotKey.isGlobalAvailable && !taps.last!.isActive,
                    "Stop during tap startup must prevent either backend from being resurrected")
        print("PASS backend transitions: injected tap primary/native fallback, stale notifications, suspension, failed recovery, revocation, startup/stop race")
    }

    @MainActor private static func checkEventTap(_ key: KeyboardFixture) async throws {
        guard AXIsProcessTrusted() else {
            print("SKIP event-tap integration: AXIsProcessTrusted is false; no Accessibility prompt requested")
            return
        }
        var callbacks = 0
        var hotKey: GlobalHotKey? = GlobalHotKey(shortcut: key.shortcut, automaticallyStart: false) { callbacks += 1 }
        weak var weakHotKey = hotKey
        defer { hotKey?.stop() }
        // Prevent consumption of physical keystrokes while testing the real tap lifecycle.
        hotKey!.isSuspended = true
        hotKey!.start(requestAccess: false)
        try require(hotKey!.isActive, "Trusted integration: event tap must be created and enabled")
        // Test-only reflection reaches the real port/source without adding production testing API.
        func field<T>(_ object: Any, _ name: String, as type: T.Type) -> T? {
            guard let value = Mirror(reflecting: object).children.first(where: { $0.label == name })?.value else {
                return nil
            }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional { return mirror.children.first?.value as? T }
            return value as? T
        }
        var driver = field(hotKey!, "eventTapDriver", as: AnyObject.self)
        weak var weakDriver = driver
        guard let lock = driver.flatMap({ field($0, "lock", as: NSLock.self) }) else {
            throw HotKeyCheckError(message: "Trusted integration: event-tap driver fixture needs updating")
        }
        let (driverTap, driverSource, driverLoop) = lock.withLock {
            (field(driver!, "eventTap", as: CFMachPort.self),
             field(driver!, "runLoopSource", as: CFRunLoopSource.self),
             field(driver!, "runLoop", as: CFRunLoop.self))
        }
        guard let tap = driverTap, let source = driverSource, let loop = driverLoop else {
            throw HotKeyCheckError(message: "Trusted integration: eventTap/runLoopSource/runLoop lifecycle fixture needs updating")
        }
        try require(!CFEqual(loop, CFRunLoopGetMain()), "Event tap must run on a dedicated run loop")
        try require(CFMachPortIsValid(tap) && CFRunLoopSourceIsValid(source), "Live tap resources must be valid")
        try require(CFRunLoopContainsSource(loop, source, .defaultMode), "Tap source must be installed on its worker")
        try require(!CFRunLoopContainsSource(CFRunLoopGetMain(), source, .defaultMode), "Main must not host the tap source")
        let results = ConcurrentCheckResults()
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            CGEvent.tapEnable(tap: tap, enable: false)
            try require(!hotKey!.isActive, "Disabled real tap must report inactive")
            let completed = DispatchSemaphore(value: 0)
            let owner = hotKey!
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                defer { completed.signal() }
                results.run {
                    try require(!Thread.isMainThread, "Tap run-loop work must execute off main")
                    let notificationEvent = try key.event()
                    try require(!owner.handle(type: type, event: notificationEvent), "Disable notification must pass through")
                    try require(owner.isActive, "Disable notification must re-enable the real tap")
                }
            }
            CFRunLoopWakeUp(loop)
            try require(completed.wait(timeout: .now() + 3) == .success,
                        "Real worker must recover a disabled tap while main is blocked")
            try results.verify()
        }
        hotKey!.stop()
        try require(!hotKey!.isActive, "Stop must immediately mark the real tap inactive")
        let teardownDeadline = ContinuousClock.now + .seconds(2)
        while (CFMachPortIsValid(tap) || CFRunLoopSourceIsValid(source)) && ContinuousClock.now < teardownDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try require(!hotKey!.isActive && !CFMachPortIsValid(tap) && !CFRunLoopSourceIsValid(source),
                    "Stop must disable and invalidate the real tap and source")
        try require(!CFRunLoopContainsSource(loop, source, .defaultMode), "Stop must remove the worker's source")
        hotKey = nil
        try require(weakHotKey == nil, "Real event tap must not retain its owner after teardown")
        driver = nil
        let deadline = ContinuousClock.now + .seconds(2)
        while weakDriver != nil && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try require(weakDriver == nil, "Finished worker must release its driver; Thread closure must not form a cycle")
        await drainCallbacks()
        try require(callbacks == 0, "Suspended lifecycle integration must not invoke shortcut callbacks")
        print("PASS trusted event-tap integration: dedicated worker, blocked-main recovery, teardown; no keyboard events posted")
    }
}
