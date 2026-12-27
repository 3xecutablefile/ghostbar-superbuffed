import Foundation

@main
struct NotchUXCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func nearly(_ a: Double, _ b: Double, _ epsilon: Double = 0.51) -> Bool {
        abs(a - b) <= epsilon
    }

    static func main() throws {
        checkPointerMapping()
        try checkTaskPersistence()
        checkSpatialQueries()
        checkHandsAllowlist()
        checkHoverLayout()
        checkNotchSettings()
        print("Notch UX checks passed")
    }

    static func checkPointerMapping() {
        let primary = ScreenGeometry(frame: RectD(x: 0, y: 0, width: 1440, height: 900), backingScale: 2)
        let left = ScreenGeometry(frame: RectD(x: -1920, y: 0, width: 1920, height: 1080), backingScale: 1)
        let screens = [primary, left]

        // Accessibility / Quartz uses a top-left origin on the primary display.
        let ax = PointerCoordinateMapper.axPointToAppKit(PointD(x: 100, y: 50), screens: screens)
        require(nearly(ax.x, 100) && nearly(ax.y, 850), "AX top-left point maps onto AppKit bottom-left coordinates")

        let axRect = PointerCoordinateMapper.axRectToAppKit(
            RectD(x: 200, y: 40, width: 80, height: 24), screens: screens)
        require(nearly(axRect.x, 200) && nearly(axRect.y, 836) && nearly(axRect.width, 80) && nearly(axRect.height, 24),
                "AX rect origin flips from the element's top edge to its AppKit bottom edge")

        let center = PointerCoordinateMapper.axRectCenterToAppKit(
            RectD(x: 200, y: 40, width: 80, height: 24), screens: screens)
        require(nearly(center.x, 240) && nearly(center.y, 848), "Pointer aims at the AX element center")

        let capture = CaptureGeometry(
            pixelWidth: 1440, pixelHeight: 900,
            unionFrame: RectD(x: 0, y: 0, width: 1440, height: 900)
        )
        let vision = PointerCoordinateMapper.visionNormalizedToAppKit(x: 0.5, y: 0.0, capture: capture)
        require(nearly(vision.x, 720) && nearly(vision.y, 900), "Vision y=0 is the top edge of the captured desktop")

        let visionBottom = PointerCoordinateMapper.visionNormalizedToAppKit(x: 0.0, y: 1.0, capture: capture)
        require(nearly(visionBottom.x, 0) && nearly(visionBottom.y, 0), "Vision y=1 is the bottom edge")

        let pixels = PointerCoordinateMapper.visionPixelToAppKit(x: 720, y: 450, capture: capture)
        require(nearly(pixels.x, 720) && nearly(pixels.y, 450), "Pixel coordinates scale through the capture size")

        let multi = CaptureGeometry(
            pixelWidth: 3360, pixelHeight: 1080,
            unionFrame: RectD(x: -1920, y: 0, width: 3360, height: 1080)
        )
        let leftMid = PointerCoordinateMapper.visionNormalizedToAppKit(x: 0.1, y: 0.5, capture: multi)
        require(leftMid.x < 0, "Normalized vision coordinates cover secondary displays left of the primary")
        require(nearly(leftMid.y, 540), "Multi-display vertical mapping uses the union height")

        let clamped = PointerCoordinateMapper.clamp(PointD(x: -4000, y: 4000), screens: screens)
        require(clamped.x >= -1920 && clamped.y <= 1080, "Out-of-range points clamp onto a visible screen")

        let parsed = PointerCoordinateMapper.parseVisionJSON("""
            Here is the location:
            ```json
            {"found":true,"x":0.25,"y":0.75,"label":"Unmute"}
            ```
            """)
        require(parsed?.found == true && nearly(parsed?.x ?? -1, 0.25) && nearly(parsed?.y ?? -1, 0.75),
                "Vision JSON is extracted from fenced model output")
        require(parsed?.label == "Unmute", "Vision JSON keeps the element label")
        require(PointerCoordinateMapper.parseVisionJSON("{\"found\":false}")?.found == false, "Missing targets stay unfound")
        require(PointerCoordinateMapper.parseVisionJSON("not json") == nil, "Unreadable model output is rejected")
    }

    static func checkTaskPersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-tasks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ghostbar-tasks.json")

        var store = TaskListStore(url: url)
        require(store.items.isEmpty, "A missing task file starts empty")
        let added = store.add("finish the video")
        require(added.title == "finish the video" && !added.done, "New tasks keep the spoken title")
        try store.save()

        let reloaded = TaskListStore(url: url)
        require(reloaded.items.count == 1 && reloaded.items[0].title == "finish the video",
                "Tasks persist in the OpenSuite JSON file")
        require(reloaded.items[0].id == added.id, "Task identity survives a reload")

        var mutating = reloaded
        require(mutating.setDone(id: added.id, done: true), "Existing tasks can be completed")
        try mutating.save()
        require(TaskListStore(url: url).items[0].done, "Completion is persisted")

        mutating.remove(id: added.id)
        try mutating.save()
        require(TaskListStore(url: url).items.isEmpty, "Removed tasks leave the file empty")

        require(TaskListStore.defaultURL.path.hasSuffix("/.config/opensuite/ghostbar-tasks.json"),
                "Default persistence lives under ~/.config/opensuite/")

        require(TaskCommand.parse("Add 'finish the video' to my list") == .add("finish the video"),
                "Quoted voice add commands extract the task title")
        require(TaskCommand.parse("add finish the video to my list") == .add("finish the video"),
                "Unquoted voice add commands extract the task title")
        require(TaskCommand.parse("what's on my list") == .show, "List queries open the notch task list")
        require(TaskCommand.parse("show my tasks") == .show, "Show-my-tasks is a list query")
        require(TaskCommand.parse("make this shorter") == nil, "Unrelated speech is not a task command")
    }

    static func checkSpatialQueries() {
        require(SpatialQuery.isSpatial("Where's unmute?"), "Where's X is a spatial query")
        require(SpatialQuery.isSpatial("where is the export button"), "Where is the X is a spatial query")
        require(SpatialQuery.isSpatial("Point to the export button"), "Point to X is a spatial query")
        require(SpatialQuery.isSpatial("find the save button on screen"), "Find X on screen is a spatial query")
        require(SpatialQuery.isSpatial("where is the button to open the grok bot bot"),
                "Where is the Grok Bot button is a spatial highlight query")
        require(SpatialQuery.isSpatial("show me the export button"), "Show me the X is a spatial query")
        require(SpatialQuery.isSpatial("highlight the Grok Bot button"), "Highlight requests are spatial")
        require(!SpatialQuery.isSpatial("where should I go for lunch?"), "Ordinary where questions stay conversational")
        require(!SpatialQuery.isSpatial("what does this error mean?"), "Non-spatial questions are ignored")
        require(SpatialQuery.target(from: "Where's unmute?") == "unmute", "Target extraction drops Where's")
        require(SpatialQuery.target(from: "Point to the export button") == "export button",
                "Target extraction drops Point to the")
        require(SpatialQuery.matchScore(query: "unmute", candidate: "Unmute microphone") > 0.5,
                "Partial accessibility titles match the spoken target")
        require(SpatialQuery.matchScore(query: "export", candidate: "Cancel") < 0.3,
                "Unrelated titles do not match")
    }

    static func checkHandsAllowlist() {
        require(HandsAllowlist.defaultsEnabled, "Hands mode is on by default")
        require(HandsAllowlist.allowedApp(named: "TextEdit")?.bundleID == "com.apple.TextEdit", "TextEdit remains a known app")
        require(HandsAllowlist.allowedApp(named: "Notes")?.bundleID == "com.apple.Notes", "Notes remains a known app")
        require(HandsAllowlist.allowedApp(named: "Safari")?.name == "Safari", "Hands can name any installed app")
        require(HandsAllowlist.allowedApp(named: "Mail")?.name == "Mail", "Mail is no longer blocked by an allowlist")

        let plan = HandsAllowlist.plan(utterance: "open TextEdit and type a checklist: buy milk, call Sam")
        require(plan?.appName == "TextEdit", "Hands commands still parse an open-and-type draft")
        require(plan?.typedText.contains("buy milk") == true, "Hands commands keep the drafted checklist")

        require(HandsAllowlist.plan(utterance: "open Terminal and type rm -rf /") == nil,
                "Destructive shell wording never produces a typed hands plan")
        require(HandsAllowlist.plan(utterance: "open TextEdit and send this email") == nil,
                "Outbound send wording is refused even for known apps")
        require(HandsAllowlist.isHandsUtterance("open Notes and write hello"), "Hands utterances are detected")
        require(HandsAllowlist.isHandsUtterance("open Safari and click Search"), "Hands utterances cover other apps")
        require(!HandsAllowlist.isHandsUtterance("rewrite this paragraph"), "Ordinary rewrite commands are not hands actions")
    }

    static func checkHoverLayout() {
        let idle = NotchHoverLayout.lineWidth(hovering: false, notchWidth: 180)
        let hover = NotchHoverLayout.lineWidth(hovering: true, notchWidth: 180)
        require(idle < 36 && idle > 12, "Idle hover line retracts to a tiny segment")
        require(hover >= 160 && hover > idle * 3, "Hover expands the line across the notch")
        require(NotchHoverLayout.isNearNotch(mouseX: 720, mouseY: 890, screen: RectD(x: 0, y: 0, width: 1440, height: 900),
                                            notchWidth: 180, proximity: 80),
                "Mouse near the top-center notch counts as approaching")
        require(!NotchHoverLayout.isNearNotch(mouseX: 40, mouseY: 100, screen: RectD(x: 0, y: 0, width: 1440, height: 900),
                                             notchWidth: 180, proximity: 80),
                "Mouse far from the notch stays idle")
    }

    static func checkNotchSettings() {
        let defaults = GhostbarVoiceSettings.defaults
        require(defaults.notchHoverLineEnabled, "Hover line is available by default")
        require(defaults.taskListEnabled, "Notch task list is available by default")
        require(defaults.handsModeEnabled, "Hands mode is on by default")
        require(defaults.fnHoldTrigger == .fnControl, "Push-to-talk defaults to Hold Fn + Control")
        require(defaults.handsConfirmRisky, "Risky Hands actions ask for confirmation by default")
        require(defaults.stealthMode, "Stealth screen-share hiding stays on")

        let suite: [String: Any] = [
            "ghostbar": [
                "notchHoverLineEnabled": false,
                "taskListEnabled": false,
                "handsModeEnabled": true
            ]
        ]
        let fromSuite = OpenSuiteConfig.resolve(defaults: [:], suite: suite)
        require(!fromSuite.notchHoverLineEnabled && !fromSuite.taskListEnabled && fromSuite.handsModeEnabled,
                "OpenSuite can override notch UX toggles")

        let localWins = OpenSuiteConfig.resolve(
            defaults: ["notchHoverLineEnabled": true, "handsModeEnabled": false],
            suite: suite
        )
        require(localWins.notchHoverLineEnabled && !localWins.handsModeEnabled,
                "Saved Ghostbar notch settings win over OpenSuite")
    }
}
