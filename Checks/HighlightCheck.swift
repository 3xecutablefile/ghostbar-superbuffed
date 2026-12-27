import Foundation

@main
struct HighlightCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func nearly(_ a: Double, _ b: Double, _ epsilon: Double = 0.51) -> Bool {
        abs(a - b) <= epsilon
    }

    static func main() {
        checkRouting()
        checkHighlightJSON()
        checkCoordinateConversion()
        checkCalloutClamping()
        print("Highlight checks passed")
    }

    static func checkRouting() {
        let grok = "where is the button to open the grok bot bot"
        require(SpatialQuery.isSpatial(grok), "The Grok Bot where-is question is a visual highlight query")
        require(VoiceActionRouter.plan(utterance: grok, selectedText: "", appName: "Finder").kind == .point,
                "Where is the Grok Bot button routes to the highlight path instead of text-only chat")

        let cleaned = DictationCleanup.local(grok)
        require(SpatialQuery.isSpatial(cleaned), "Cleanup punctuation still leaves a spatial Grok Bot query")
        require(VoiceActionRouter.plan(utterance: cleaned, selectedText: "", appName: "Finder").kind == .point,
                "Cleaned Fn+Control speech still takes the highlight path")

        require(SpatialQuery.isSpatial("show me the export button"), "Show me routes to visual highlight")
        require(SpatialQuery.isSpatial("point to the save button"), "Point to routes to visual highlight")
        require(SpatialQuery.isSpatial("find the button to open Grok Bot"), "Find the button routes to visual highlight")
        require(SpatialQuery.isSpatial("highlight the Grok Bot button"), "Highlight requests take the visual path")
        require(VoiceActionRouter.plan(utterance: "show me the Grok Bot button", selectedText: "", appName: "Finder").kind == .point,
                "Show-me questions do not stay in plain text chat")
        require(!SpatialQuery.isSpatial("where should I go for lunch?"), "Ordinary where questions stay conversational")
        require(!SpatialQuery.isSpatial("show me how photosynthesis works"), "Show-me explanations stay conversational")
        require(VoiceActionRouter.plan(utterance: "what does this error mean?", selectedText: "", appName: "Xcode").kind == .answer,
                "Non-spatial questions still answer in text")
    }

    static func checkHighlightJSON() {
        let byIndex = HighlightActionParser.parse("""
            Here:
            ```json
            {"action":"highlight","elementIndex":2,"label":"Open Grok Bot","message":"This button opens Grok Bot."}
            ```
            """)
        require(byIndex?.elementIndex == 2, "Highlight JSON keeps the Accessibility element index")
        require(byIndex?.label == "Open Grok Bot", "Highlight JSON keeps the concise label")
        require(byIndex?.message.contains("Grok Bot") == true, "Highlight JSON keeps the short message")

        let byRect = HighlightActionParser.parse(
            #"{"action":"highlight","x":120,"y":40,"width":88,"height":28,"label":"Grok Bot"}"#
        )
        require(byRect?.rect?.x == 120 && byRect?.rect?.y == 40, "Explicit highlight coordinates are parsed")
        require(byRect?.rect?.width == 88 && byRect?.rect?.height == 28, "Explicit highlight size is parsed")
        require(byRect?.normalized == false, "Screen-point highlight boxes are not treated as normalized")

        let nested = HighlightActionParser.parse(
            #"{"type":"highlight","element":{"x":200,"y":40,"width":80,"height":24},"label":"Unmute"}"#
        )
        require(nested?.rect?.midX == 240 && nested?.rect?.midY == 52, "Nested Accessibility rects are accepted")

        let normalized = HighlightActionParser.parse(
            #"{"action":"highlight","x":0.25,"y":0.10,"width":0.08,"height":0.04,"normalized":true,"label":"Search"}"#
        )
        require(normalized?.normalized == true, "Normalized screenshot boxes stay marked as normalized")

        require(HighlightActionParser.parse(#"{"action":"highlight"}"#) == nil,
                "Highlight JSON without an index or box is rejected")
        require(HighlightActionParser.parse("click on it") == nil, "Plain text is not a highlight action")
    }

    static func checkCoordinateConversion() {
        let primary = ScreenGeometry(frame: RectD(x: 0, y: 0, width: 1440, height: 900), backingScale: 2)
        let left = ScreenGeometry(frame: RectD(x: -1920, y: 0, width: 1920, height: 1080), backingScale: 1)
        let screens = [primary, left]
        let capture = CaptureGeometry(
            pixelWidth: 2880, pixelHeight: 1800,
            unionFrame: RectD(x: 0, y: 0, width: 1440, height: 900)
        )
        let elements = [
            AXIndexedElement(index: 0, role: "AXButton", title: "Cancel",
                             rect: RectD(x: 20, y: 20, width: 60, height: 22)),
            AXIndexedElement(index: 2, role: "AXButton", title: "Open Grok Bot",
                             rect: RectD(x: 200, y: 40, width: 80, height: 24))
        ]

        let indexed = HighlightAction(elementIndex: 2, rect: nil, normalized: false,
                                      label: "Open Grok Bot", message: "Here")
        let fromIndex = HighlightResolver.resolveAppKitRect(indexed, elements: elements, capture: capture, screens: screens)
        require(fromIndex != nil, "An AX element index resolves to a highlight box")
        require(nearly(fromIndex?.x ?? -1, 200) && nearly(fromIndex?.y ?? -1, 836),
                "AX top-left frames convert to AppKit bottom-left highlight rects")
        require(nearly(fromIndex?.width ?? -1, 80) && nearly(fromIndex?.height ?? -1, 24),
                "AX highlight boxes keep the element size")

        let explicit = HighlightAction(elementIndex: nil,
                                       rect: RectD(x: 200, y: 40, width: 80, height: 24),
                                       normalized: false, label: "Grok Bot", message: "")
        let fromRect = HighlightResolver.resolveAppKitRect(explicit, elements: elements, capture: capture, screens: screens)
        require(nearly(fromRect?.y ?? -1, 836), "Explicit Quartz boxes convert onto AppKit screen coordinates")

        let norm = HighlightAction(elementIndex: nil,
                                   rect: RectD(x: 0.0, y: 0.0, width: 0.1, height: 0.1),
                                   normalized: true, label: "Corner", message: "")
        let fromNorm = HighlightResolver.resolveAppKitRect(norm, elements: [], capture: capture, screens: screens)
        require(nearly(fromNorm?.x ?? -1, 0) && nearly(fromNorm?.maxY ?? -1, 900),
                "Normalized screenshot boxes map from the top-left of the captured desktop")
        require(nearly(fromNorm?.width ?? -1, 144) && nearly(fromNorm?.height ?? -1, 90),
                "Normalized highlight size scales through the capture union, not Retina pixels")

        let pixels = HighlightAction(elementIndex: nil,
                                     rect: RectD(x: 1440, y: 0, width: 288, height: 180),
                                     normalized: false, label: "Pixels", message: "")
        let fromPixels = HighlightResolver.resolveAppKitRect(pixels, elements: [], capture: capture, screens: screens)
        require(nearly(fromPixels?.x ?? -1, 720) && nearly(fromPixels?.maxY ?? -1, 900),
                "Screenshot pixel boxes scale through the capture size onto AppKit points")
    }

    static func checkCalloutClamping() {
        let screen = RectD(x: 0, y: 0, width: 1440, height: 900)
        let nearTop = RectD(x: 40, y: 860, width: 80, height: 24)
        let topLayout = HighlightLayout.callout(target: nearTop, labelWidth: 120, labelHeight: 24, screen: screen)
        require(topLayout.pill.maxY <= screen.maxY - 4, "A callout near the top stays inside the screen")
        require(topLayout.pill.minY >= screen.minY + 4, "A clamped callout stays above the bottom edge")
        require(topLayout.pill.minX >= screen.minX + 4 && topLayout.pill.maxX <= screen.maxX - 4,
                "A callout near the top stays inside the horizontal screen bounds")

        let nearRight = RectD(x: 1380, y: 400, width: 50, height: 24)
        let rightLayout = HighlightLayout.callout(target: nearRight, labelWidth: 140, labelHeight: 24, screen: screen)
        require(rightLayout.pill.maxX <= screen.maxX - 4, "A callout near the right edge is clamped inside the screen")
        require(rightLayout.pill.minX >= screen.minX + 4, "A right-edge callout does not leave the left edge")

        let secondary = RectD(x: -1920, y: 0, width: 1920, height: 1080)
        let leftTarget = RectD(x: -1900, y: 40, width: 70, height: 22)
        let leftLayout = HighlightLayout.callout(target: leftTarget, labelWidth: 110, labelHeight: 24, screen: secondary)
        require(leftLayout.pill.minX >= secondary.minX + 4, "Secondary-display callouts stay on that display")
        require(leftLayout.pill.maxX <= secondary.maxX - 4, "Secondary-display callouts do not spill onto the primary screen")
    }
}
