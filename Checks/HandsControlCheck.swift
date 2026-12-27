import Foundation

private final class MemorySettings: SettingsResetStore {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) {
        if let value { values[key] = value } else { values.removeValue(forKey: key) }
    }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main
struct HandsControlCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func nearly(_ a: Double, _ b: Double, _ epsilon: Double = 0.51) -> Bool {
        abs(a - b) <= epsilon
    }

    static func main() throws {
        checkActionParsing()
        checkCoordinateMapping()
        checkLoopSafety()
        checkFnControlHold()
        checkHandsRouting()
        checkCursorInterpolation()
        try checkResetPreservesCredentials()
        print("Hands control checks passed")
    }

    static func checkActionParsing() {
        let click = HandsActionParser.parse("""
            Next step:
            ```json
            {"action":"click","x":0.25,"y":0.75,"label":"Search"}
            ```
            """)
        require(click?.kind == .click && click?.point?.normalized == true, "Normalized click JSON is parsed")
        require(click?.label == "Search", "Click JSON keeps the visible label")

        let ax = HandsActionParser.parse(#"{"action":"click","element":{"x":100,"y":40,"width":80,"height":24}}"#)
        require(ax?.axRect?.midX == 140 && ax?.axRect?.midY == 52, "Accessibility element rects are accepted")

        require(HandsActionParser.parse(#"{"action":"open_app","name":"Safari"}"#)?.name == "Safari", "open_app keeps the app name")
        require(HandsActionParser.parse(#"{"action":"open_url","url":"https://example.com"}"#)?.url == "https://example.com",
                "open_url accepts https")
        require(HandsActionParser.parse(#"{"action":"open_url","url":"file:///etc/passwd"}"#) == nil, "Non-http URLs are rejected")
        require(HandsActionParser.parse(#"{"action":"type_text","text":"hello"}"#)?.text == "hello", "type_text keeps Unicode-ready text")
        require(HandsActionParser.parse(#"{"action":"hotkey","keys":"cmd+l"}"#)?.keys == "cmd+l", "hotkey keeps the chord")
        require(HandsActionParser.parse(#"{"action":"press_key","key":"return"}"#)?.keys == "return", "press_key accepts key")
        require(HandsActionParser.parse(#"{"action":"scroll","x":0.5,"y":0.5,"dx":0,"dy":-120}"#)?.dy == -120, "scroll keeps deltas")
        let drag = HandsActionParser.parse(#"{"action":"drag","fromX":0.32,"fromY":0.71,"toX":0.48,"toY":0.55,"reason":"Move the knight"}"#)
        require(drag?.kind == .drag && drag?.point?.x == 0.32 && drag?.point?.y == 0.71, "drag JSON keeps fromX/fromY")
        require(drag?.destPoint?.x == 0.48 && drag?.destPoint?.y == 0.55, "drag JSON keeps toX/toY")
        let aliased = HandsActionParser.parse(#"{"action":"drag","x":0.20,"y":0.40,"toX":0.60,"toY":0.80}"#)
        require(aliased?.kind == .drag && aliased?.point?.x == 0.20 && aliased?.point?.y == 0.40,
                "drag JSON accepts x/y as the grab point")
        require(aliased?.destPoint?.x == 0.60 && aliased?.destPoint?.y == 0.80, "drag JSON accepts toX/toY aliases")
        require(HandsActionParser.parse(#"{"action":"drag","fromX":0.1,"fromY":0.2}"#) == nil, "drag without a drop point is rejected")
        require(HandsActionParser.parse(#"{"action":"wait","ms":250}"#)?.waitMs == 250, "wait keeps the delay")
        require(HandsActionParser.parse(#"{"action":"done","summary":"Opened Safari."}"#)?.summary == "Opened Safari.",
                "done keeps the completion summary")
        require(HandsActionParser.parse("not json") == nil, "Unreadable model output is rejected")
        require(HandsActionParser.parse(#"{"action":"click"}"#) == nil, "Clicks without coordinates are rejected")

        require(HandsKeyMap.parse("cmd+l")?.keyCode == 37 && HandsKeyMap.parse("cmd+l")?.command == true, "cmd+l maps to L")
        require(HandsKeyMap.parse("return")?.keyCode == 36, "return maps to the Return key")
        require(HandsKeyMap.parse("escape")?.keyCode == 53, "escape maps to Escape")
        require(HandsRisk.isRisky(HandsAction(kind: .click, label: "Send")), "Send clicks are risky")
        require(!HandsRisk.isRisky(HandsAction(kind: .click, label: "Search")), "Ordinary Search clicks are not risky")
        require(HandsIntent.isHandsUtterance("open Safari and search for weather"), "Hands accepts any installed app")
        require(HandsIntent.isHandsUtterance("click the search button"), "Click commands are Hands utterances")
        require(HandsIntent.isHandsUtterance("play the best chess move"), "Play commands are Hands utterances")
        require(HandsIntent.isHandsUtterance("move the knight to f3"), "Move commands are Hands utterances")
        require(HandsIntent.isHandsUtterance("drag this piece to e4"), "Drag commands are Hands utterances")
        require(!HandsIntent.isHandsUtterance("what is the capital of France"), "Informational questions are not Hands utterances")
    }

    static func checkHandsRouting() {
        require(VoiceActionRouter.plan(utterance: "play the best chess move", selectedText: "", appName: "Chess").kind == .hands,
                "Play the best chess move routes to Hands")
        require(VoiceActionRouter.plan(utterance: "move the knight to f3", selectedText: "", appName: "Chess").kind == .hands,
                "Move the knight routes to Hands")
        require(VoiceActionRouter.plan(utterance: "drag this piece to e4", selectedText: "", appName: "Chess").kind == .hands,
                "Drag this piece routes to Hands")
        require(VoiceActionRouter.plan(utterance: "what is the capital of France", selectedText: "", appName: "Safari").kind == .answer,
                "Informational questions stay in plain text answers")
        require(VoiceActionRouter.plan(utterance: "where is the button", selectedText: "", appName: "Finder").kind == .point,
                "Where-is button questions stay on the highlight path")
        require(VoiceActionRouter.plan(utterance: "play the best chess move", selectedText: "", appName: "Chess",
                                       handsModeEnabled: true, fnHoldActionMode: true).kind == .hands,
                "Hands routing stays active when Hands mode and Voice-to-Action are on")
    }

    static func checkCursorInterpolation() {
        let start = PointD(x: 10, y: 20)
        let end = PointD(x: 110, y: 220)
        let path = HandsCursorMotion.interpolate(from: start, to: end, steps: 18)
        require(path.count == 18, "Cursor interpolation emits the requested step count")
        require(nearly(path.last?.x ?? -1, 110) && nearly(path.last?.y ?? -1, 220),
                "Ease-out interpolation finishes on the target")
        require(path[0].x > start.x && path[0].x < end.x, "The first ease-out step leaves the start toward the target")
        let mid = path[8]
        let linearMidX = start.x + (end.x - start.x) * (9.0 / 18.0)
        require(mid.x > linearMidX, "Ease-out interpolation is ahead of a linear midpoint")
        require(HandsCursorMotion.easeOut(0) == 0 && HandsCursorMotion.easeOut(1) == 1, "Ease-out stays pinned at the endpoints")
        require(HandsCursorMotion.moveSteps >= 16 && HandsCursorMotion.moveSteps <= 20, "Cursor travel uses about 16–20 steps")
        require(HandsCursorMotion.dragSteps >= 18 && HandsCursorMotion.dragSteps <= 24, "Drag travel uses about 18–24 steps")
    }

    static func checkCoordinateMapping() {
        let primary = ScreenGeometry(frame: RectD(x: 0, y: 0, width: 1440, height: 900), backingScale: 2)
        let left = ScreenGeometry(frame: RectD(x: -1920, y: 0, width: 1920, height: 1080), backingScale: 1)
        let screens = [primary, left]
        let capture = CaptureGeometry(
            pixelWidth: 2880, pixelHeight: 1800,
            unionFrame: RectD(x: 0, y: 0, width: 1440, height: 900)
        )

        let top = PointerCoordinateMapper.visionNormalizedToQuartz(x: 0.5, y: 0.0, capture: capture, screens: screens)
        require(nearly(top.x, 720) && nearly(top.y, 0), "Normalized y=0 maps to the Quartz top edge")

        let bottom = PointerCoordinateMapper.visionNormalizedToQuartz(x: 0.0, y: 1.0, capture: capture, screens: screens)
        require(nearly(bottom.x, 0) && nearly(bottom.y, 900), "Normalized y=1 maps to the Quartz bottom edge")

        let retina = PointerCoordinateMapper.handsPointToQuartz(
            x: 0.25, y: 0.5, normalized: true, capture: capture, screens: screens)
        require(nearly(retina.x, 360) && nearly(retina.y, 450), "Retina backing scale does not change point mapping")

        let pixels = PointerCoordinateMapper.handsPointToQuartz(
            x: 720, y: 450, normalized: false, capture: capture, screens: screens)
        require(nearly(pixels.x, 360) && nearly(pixels.y, 225), "Pixel coordinates scale through the capture size")

        let multi = CaptureGeometry(
            pixelWidth: 3360, pixelHeight: 1080,
            unionFrame: RectD(x: -1920, y: 0, width: 3360, height: 1080)
        )
        let leftMid = PointerCoordinateMapper.visionNormalizedToQuartz(x: 0.1, y: 0.5, capture: multi, screens: screens)
        require(leftMid.x < 0, "Normalized Hands coordinates cover secondary displays left of the primary")

        let ax = PointerCoordinateMapper.axRectCenterToQuartz(RectD(x: 200, y: 40, width: 80, height: 24))
        require(nearly(ax.x, 240) && nearly(ax.y, 52), "AX element centers stay in Quartz coordinates")
    }

    static func checkLoopSafety() {
        var loop = HandsLoop()
        loop.start()
        require(loop.shouldContinue && HandsLoop.maxSteps == 15, "Hands loop starts with a 15-step cap")
        for expected in 1...15 {
            require(loop.beginStep() == expected, "Hands loop advances through step \(expected)")
            loop.record("step \(expected)")
        }
        require(loop.beginStep() == nil, "A 16th step is refused")
        loop.enforceCap()
        require(loop.stopReason == .stepCap && !loop.running, "Hitting the step cap stops the loop")

        var aborted = HandsLoop()
        aborted.start()
        _ = aborted.beginStep()
        aborted.abort()
        require(aborted.stopReason == .aborted && !aborted.shouldContinue, "Escape or mouse abort stops the loop")

        var stopped = HandsLoop()
        stopped.start()
        stopped.stopByUser()
        require(stopped.stopReason == .stopped && stopped.beginStep() == nil, "Stop ends the loop immediately")

        var done = HandsLoop()
        done.start()
        _ = done.beginStep()
        done.finishDone()
        require(done.stopReason == .done && !done.running, "done ends the loop")

        require(HandsAbort.mouseMoved(from: PointD(x: 10, y: 10), to: PointD(x: 30, y: 10)),
                "Manual mouse travel past the threshold aborts")
        require(!HandsAbort.mouseMoved(from: PointD(x: 10, y: 10), to: PointD(x: 12, y: 11)),
                "Tiny jitter does not abort")
        require(HandsAbort.shouldIgnoreSynthesizedMove(synthesizing: true),
                "Synthesized cursor motion does not count as a manual abort")
    }

    static func checkFnControlHold() {
        require(GhostbarVoiceSettings.defaults.fnHoldTrigger == .fnControl, "Hold Fn + Control is the default trigger")
        require(FnControlHoldMachine.defaultDebounce == 0.15, "Fn+Control debounce is about 150 ms")

        var singleFn = FnControlHoldMachine()
        require(singleFn.handleFlags(fnDown: true, controlDown: false, at: 1.00) == nil, "Single Fn does not arm Fn+Control")
        require(!singleFn.pending && !singleFn.chordDown, "Single Fn stays ignored in fnControl mode")
        require(singleFn.handleDebounceElapsed(at: 1.20) == nil, "Single Fn never starts recording")
        require(singleFn.handleFlags(fnDown: false, controlDown: false, at: 1.25) == nil, "Releasing single Fn stays idle")

        var singleControl = FnControlHoldMachine()
        _ = singleControl.handleFlags(fnDown: false, controlDown: true, at: 1.40)
        require(!singleControl.pending, "Single Control does not arm the hold")

        var hold = FnControlHoldMachine()
        require(hold.handleFlags(fnDown: true, controlDown: true, at: 2.00) == nil, "Fn+Control down arms debounce")
        require(hold.handleDebounceElapsed(at: 2.10) == nil, "Debounce does not fire early")
        require(hold.handleDebounceElapsed(at: 2.16) == .start, "Holding Fn+Control past debounce starts listening")
        require(hold.recording, "Recording stays active while the chord is held")
        require(hold.handleFlags(fnDown: false, controlDown: true, at: 2.80) == .stop, "Release executes and stops listening")
        require(!hold.recording && !hold.chordDown, "Stop returns to idle")

        var combo = FnControlHoldMachine()
        _ = combo.handleFlags(fnDown: true, controlDown: true, at: 3.00)
        require(combo.handleOtherKey() == nil, "Another non-modifier key cancels the pending hold")
        require(combo.cancelled && !combo.pending, "Fn+Control+key leaves the hold cancelled")
        require(combo.handleDebounceElapsed(at: 3.20) == nil, "Cancelled holds never start recording")
        require(combo.handleFlags(fnDown: false, controlDown: false, at: 3.30) == nil,
                "Release after a cancelled chord does not stop a recording that never started")

        var tap = FnControlHoldMachine()
        _ = tap.handleFlags(fnDown: true, controlDown: true, at: 4.00)
        require(tap.handleFlags(fnDown: false, controlDown: false, at: 4.05) == nil, "A quick tap before debounce does not start")
    }

    static func checkResetPreservesCredentials() throws {
        let store = MemorySettings()
        store.set("secret-key", forKey: "backendAPIKey")
        store.set("openCode", forKey: "backendSource")
        store.set("openai/gpt-4.1", forKey: "openCodeSelectedModel")
        store.set("https://example.invalid", forKey: "backendURL")
        store.set("fn", forKey: "fnHoldTrigger")
        store.set(false, forKey: "handsModeEnabled")
        store.set(false, forKey: "notchHoverLineEnabled")
        store.set(42, forKey: "toggleShortcutModifiers")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-reset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        let original: [String: Any] = [
            "schemaVersion": 1,
            "openpad": ["trigger": "rightOption"],
            "ghostbar": ["fnHoldTrigger": "fn", "handsModeEnabled": false]
        ]
        try JSONSerialization.data(withJSONObject: original).write(to: url)

        SettingsReset.apply(to: store, suiteURL: url)

        require(store.object(forKey: "backendAPIKey") as? String == "secret-key", "Reset keeps saved Keychain-backed API keys")
        require(store.object(forKey: "backendSource") as? String == "openCode", "Reset keeps the selected provider source")
        require(store.object(forKey: "openCodeSelectedModel") as? String == "openai/gpt-4.1",
                "Reset keeps OpenCode model discovery selections")
        require(store.object(forKey: "backendURL") as? String == "https://example.invalid", "Reset keeps the custom endpoint")
        require(store.object(forKey: "fnHoldTrigger") as? String == "fnControl", "Reset restores Hold Fn + Control")
        require(store.object(forKey: "handsModeEnabled") as? Bool == true, "Reset turns Hands mode on")
        require(store.object(forKey: "notchHoverLineEnabled") as? Bool == true, "Reset turns the notch line on")
        require(store.object(forKey: "toggleShortcutModifiers") == nil, "Reset restores default hotkeys")

        let written = OpenSuiteConfig.load(from: url)!
        require((written["openpad"] as? [String: Any])?["trigger"] as? String == "rightOption",
                "Reset keeps unrelated OpenPad keys")
        require((written["ghostbar"] as? [String: Any])?["fnHoldTrigger"] as? String == "fnControl",
                "Reset writes the new push-to-talk default")
        require(OpenSuiteConfig.bool((written["ghostbar"] as? [String: Any])?["handsModeEnabled"]) == true,
                "Reset writes Hands mode on")
    }
}
