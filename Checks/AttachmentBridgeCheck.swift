// Swift 5.9 / macOS: actual WKWebViewWrapper + integrated ChatHTML, with no visible window or networking.
import AppKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

private struct BridgeFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw BridgeFailure(message) }
}

private final class FixtureDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { NSPoint(x: 30, y: 30) }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

private final class FixtureWrapper: WKWebViewWrapper, WKNavigationDelegate {
    var requests: [URLRequest] = []
    var streamParsers: [StreamParser] = []
    var bridgeMessages: [[String: Any]] = []
    var pickerCalls = 0
    var domDropCalls = 0
    var clearCalls = 0
    var unexpectedCalls: [String] = []
    var domDropPasteboard: NSPasteboard?
    var loaded = false
    var navigationFailed = false
    var loadCalls = 0
    var captureCalls = 0
    var capturePermissionRequests = 0
    var captureAllowed = true
    var capturePixels: String?

    override func loadHTML() { loadCalls += 1 } // Configure observation before the page starts its bridge calls.
    func loadFixturePage() {
        view.navigationDelegate = self
        super.loadHTML()
    }

    override func fetchModels() {
        view.evaluateJavaScript("receiveModels(['attachment-fixture'], 'openai', 'attachment-fixture');setWebSearchAvailable(true)", completionHandler: nil)
    }
    override func checkWhisperInstall() { view.evaluateJavaScript("onWhisperStatus(false,false)", completionHandler: nil) }
    override func sendSavedModel() { view.evaluateJavaScript("setSavedModel('attachment-fixture')", completionHandler: nil) }
    override func sendAlwaysOnTop() { view.evaluateJavaScript("setAlwaysOnTopState(false)", completionHandler: nil) }
    override func sendShortcut() {}
    override func sendCaptureShortcut() {}
    override func sendScreenshotPrompt() { view.evaluateJavaScript("setScreenshotPrompt(null)", completionHandler: nil) }

    override func captureScreenshot(quickCaptureID: String? = nil, preflight: () -> Bool = { true },
                                    requestPermission: () -> Void = {}, capture: @escaping () -> String? = { nil }) {
        captureCalls += 1
        let pixels = capturePixels
        super.captureScreenshot(quickCaptureID: quickCaptureID, preflight: { self.captureAllowed },
                                requestPermission: { self.capturePermissionRequests += 1 }, capture: { pixels })
    }

    override func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "pickAttachments":
            pickerCalls += 1 // Verify the real button/bridge without opening a modal picker.
        case "dropAttachments":
            domDropCalls += 1
            // Substitute only the process-global drag pasteboard; use the unchanged native importer.
            if let pasteboard = domDropPasteboard { _ = (view as? AttachmentWebView)?.importPasteboard?(pasteboard) }
        case "sendMessage":
            if let body = message.body as? [String: Any] { bridgeMessages.append(body) }
            super.userContentController(controller, didReceive: message)
        case "clearChat":
            clearCalls += 1
            super.userContentController(controller, didReceive: message)
        case "quickCapture", "captureScreen":
            // Run the real ID validation/routing; captureScreenshot substitutes permission and prepared pixels.
            super.userContentController(controller, didReceive: message)
        case "loadModels", "checkWhisper", "initModel", "removeAttachment", "stopStream", "stopRecording":
            super.userContentController(controller, didReceive: message)
        case "saveModel": break // Never persist a fixture choice.
        default: unexpectedCalls.append(message.name) // No clipboard/settings/capture/microphone side effects.
        }
    }

    override func startStream(req: URLRequest, parser: StreamParser) {
        requests.append(req) // Keep real validation, immutable-store lookup, and request building; stop before URLSession.
        streamParsers.append(parser)
        let sources = String(decoding: try! JSONSerialization.data(withJSONObject: parser.sources), as: UTF8.self)
        view.evaluateJavaScript("appendToken('Fixture response.');receiveSources(\(sources));endStream(false)", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { navigationFailed = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { navigationFailed = true }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
    }
}

@main
struct AttachmentBridgeCheck {
    @MainActor static func main() async {
        do { try await run() }
        catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }

    @MainActor private static func wait(_ label: String, until condition: () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if try await condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw BridgeFailure("Timed out: " + label)
    }

    @MainActor private static func js(_ wrapper: FixtureWrapper, _ expression: String) async throws -> Any {
        try await wrapper.view.evaluateJavaScript(expression) ?? NSNull()
    }

    @MainActor private static func checkJS(_ wrapper: FixtureWrapper, _ expression: String, _ label: String) async throws {
        let result = try await js(wrapper, expression)
        try require(result as? Bool == true, label)
    }

    @MainActor private static func clear(_ wrapper: FixtureWrapper) async throws {
        let previous = wrapper.clearCalls
        _ = try await js(wrapper, "document.getElementById('clear-chat-btn').click();if (uiDialog.open) document.getElementById('dialog-confirm')?.click();true")
        try await wait("native clearChat bridge") { wrapper.clearCalls == previous + 1 }
    }

    private static func tiffFixture() throws -> Data {
        let context = CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.tiff.identifier as CFString, 1, nil) else {
            throw BridgeFailure("TIFF fixture encoder unavailable")
        }
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { throw BridgeFailure("TIFF fixture encoding failed") }
        return bytes as Data
    }

    @MainActor static func run() async throws {
        isolateBackendConfiguration()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // Argument-domain values are process-local and precede saved defaults. No user domain is read or changed.
        UserDefaults.standard.setVolatileDomain([
            "backendType": "openai", "backendURL": "https://attachment-check.invalid/v1", "backendAPIKey": "",
            "systemPrompt": "", "selectedModel": "attachment-fixture", "alwaysOnTop": false
        ], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-attachment-bridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var pasteboards: [NSPasteboard] = []
        defer { for board in pasteboards { board.releaseGlobally() } }
        func board() -> NSPasteboard {
            let value = NSPasteboard(name: .init("ghostbar-attachment-check-" + UUID().uuidString))
            pasteboards.append(value)
            return value
        }
        func file(_ name: String, _ text: String) throws -> URL {
            let url = directory.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            return url
        }

        let first = try file("pasted.fixture", "Native file paste fixture α")
        let second = try file("pasted.json", "{\"fixture\":true}")
        let nativeDrop = try file("native-drop.md", "# Native drop fixture")
        let domDrop = try file("dom-drop.csv", "type,value\ndom,fixture")
        let wrapper = FixtureWrapper(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        defer { wrapper.view.configuration.userContentController.removeAllScriptMessageHandlers() }
        guard let view = wrapper.view as? AttachmentWebView else { throw BridgeFailure("Wrapper did not construct AttachmentWebView") }
        wrapper.loadFixturePage()
        try await wait("integrated ChatHTML load") { wrapper.loaded || wrapper.navigationFailed }
        try require(!wrapper.navigationFailed, "Integrated ChatHTML navigation failed")
        try await wait("fixture model initialization") { try await js(wrapper, "typeof model !== 'undefined' && model === 'attachment-fixture'") as? Bool == true }
        _ = try await js(wrapper, #"""
        window.bridgeLog = {events: [], received: [], errors: [], ends: [], tokens: [], transcriptions: [], quickReady: [], quickErrors: [], screenshotErrors: []};
        const originalReceive = window.receiveAttachments;
        window.receiveAttachments = function(files) {
          bridgeLog.events.push('receive'); bridgeLog.received.push(...files); return originalReceive(files);
        };
        const originalImporting = window.setAttachmentImporting;
        window.setAttachmentImporting = function(active) {
          bridgeLog.events.push(active ? 'begin' : 'end'); return originalImporting(active);
        };
        const originalError = window.onAttachmentError;
        window.onAttachmentError = function(message) { bridgeLog.errors.push(message); return originalError(message); };
        const originalEnd = window.endStream;
        window.endStream = function(failed) { bridgeLog.ends.push(failed); return originalEnd(failed); };
        const originalToken = window.appendToken;
        window.appendToken = function(token) { bridgeLog.tokens.push(token); return originalToken(token); };
        const originalTranscription = window.onTranscription;
        window.onTranscription = function(text) { bridgeLog.transcriptions.push(text); return originalTranscription(text); };
        const originalQuickReady = window.onQuickCaptureReady;
        window.onQuickCaptureReady = function(files, requestID) {
          bridgeLog.events.push('ready'); bridgeLog.quickReady.push({files, requestID, importing: attachmentImporting});
          return originalQuickReady?.(files, requestID);
        };
        const originalQuickError = window.onQuickCaptureError;
        window.onQuickCaptureError = function(message, requestID, permissionRequired) {
          bridgeLog.quickErrors.push({message, requestID, permissionRequired});
          return originalQuickError?.(message, requestID, permissionRequired);
        };
        const originalScreenshotError = window.onScreenshotError;
        window.onScreenshotError = function(permissionRequired) {
          bridgeLog.screenshotErrors.push(!!permissionRequired); return originalScreenshotError(permissionRequired);
        };
        true;
        """#)

        let plain = board()
        try require(plain.setString("ordinary clipboard text", forType: .string), "Prepare named text pasteboard")
        try require(view.importPasteboard?(plain) == false, "Regular text must pass through without native attachment handling")
        try await checkJS(wrapper, "pendingAttachments.length === 0 && bridgeLog.events.length === 0", "Text paste altered attachment state")
        try await checkJS(wrapper, #"""
        (() => {
          const transfer = new DataTransfer(); transfer.setData('text/plain', 'ordinary text');
          const event = new ClipboardEvent('paste', {clipboardData: transfer, bubbles: true, cancelable: true});
          document.getElementById('inp').dispatchEvent(event);
          return !event.defaultPrevented;
        })()
        """#, "DOM text paste was intercepted")

        let files = board()
        try require(files.writeObjects([first as NSURL, second as NSURL]), "Prepare Finder-style file URLs")
        try require(view.importPasteboard?(files) == true, "File URL paste not handled")
        try await wait("file URL receiveAttachments") { try await js(wrapper, "bridgeLog.received.length === 2 && !attachmentImporting") as? Bool == true }
        try await checkJS(wrapper, #"""
        bridgeLog.received.every(file => file.kind === 'text' && file.size > 0 &&
          /^[0-9a-f-]{36}$/i.test(file.id) && Object.keys(file).sort().join(',') === 'id,kind,name,size') &&
        document.querySelectorAll('#attachments .attachment').length === 2 &&
        bridgeLog.events.join(',') === 'begin,receive,end'
        """#, "File metadata/rendering/import ordering")

        let image = board()
        let tiff = try tiffFixture()
        try require(image.setData(tiff, forType: .tiff), "Prepare native TIFF-only clipboard")
        try require(view.importPasteboard?(image) == true, "TIFF-only paste not handled")
        try await wait("TIFF receiveAttachments") { try await js(wrapper, "bridgeLog.received.length === 3 && !attachmentImporting") as? Bool == true }
        try await checkJS(wrapper, #"""
        bridgeLog.received[2].kind === 'image' && bridgeLog.received[2].preview.startsWith('data:image/png;base64,') &&
        Object.keys(bridgeLog.received[2]).sort().join(',') === 'id,kind,name,preview,size' &&
        document.querySelectorAll('#attachments img').length === 1
        """#, "TIFF normalization/thumbnail metadata")

        let dropped = board()
        try require(dropped.writeObjects([nativeDrop as NSURL]), "Prepare native drop pasteboard")
        let drag = FixtureDrag(dropped)
        try require(view.draggingEntered(drag) == .copy && view.draggingUpdated(drag) == .copy, "Native file drag operation")
        try require(view.prepareForDragOperation(drag) && view.performDragOperation(drag), "Native file drop not handled")
        try await wait("native drop receiveAttachments") { try await js(wrapper, "bridgeLog.received.length === 4 && !attachmentImporting") as? Bool == true }

        let dom = board()
        try require(dom.writeObjects([domDrop as NSURL]), "Prepare DOM drop fixture")
        wrapper.domDropPasteboard = dom
        try await checkJS(wrapper, #"""
        (() => {
          const transfer = new DataTransfer();
          transfer.items.add(new File(['DOM marker, not attachment bytes'], 'dom-drop.csv', {type:'text/csv'}));
          const over = new DragEvent('dragover', {dataTransfer: transfer, bubbles:true, cancelable:true});
          const drop = new DragEvent('drop', {dataTransfer: transfer, bubbles:true, cancelable:true});
          document.getElementById('inp').dispatchEvent(over);
          document.getElementById('inp').dispatchEvent(drop);
          return over.defaultPrevented && drop.defaultPrevented;
        })()
        """#, "Native-injected DOM drop fallback did not prevent default")
        try await wait("DOM drop bridge/import") { try await js(wrapper, "bridgeLog.received.length === 5 && !attachmentImporting") as? Bool == true }
        try require(wrapper.domDropCalls == 1, "DOM drop bridge duplicated or missing")
        _ = try await js(wrapper, "document.getElementById('attach-btn').click();true")
        try await wait("picker bridge") { wrapper.pickerCalls == 1 }

        _ = try await js(wrapper, "document.getElementById('inp').value='';document.getElementById('btn').click();true")
        try await wait("attachment-only send/request") { wrapper.requests.count == 1 }
        try await wait("fixture response completion") { try await js(wrapper, "!busy") as? Bool == true }
        try require(wrapper.bridgeMessages.count == 1, "Attachment-only UI did not send exactly once")
        guard let sent = wrapper.bridgeMessages[0]["messages"] as? [[String: Any]], let user = sent.last,
              let ids = user["attachments"] as? [String], let requestData = wrapper.requests[0].httpBody,
              let payload = try JSONSerialization.jsonObject(with: requestData) as? [String: Any],
              let payloadMessages = payload["messages"] as? [[String: Any]],
              let blocks = payloadMessages.last?["content"] as? [[String: Any]] else {
            throw BridgeFailure("Missing attachment-only bridge or provider payload")
        }
        try require(ids.count == 5 && Set(ids).count == 5, "Attachment-only send lost IDs")
        try require(!(user["content"] as? String ?? "").isEmpty, "Attachment-only default prompt missing")
        try require(Set(user.keys) == Set(["role", "content", "attachments"]), "DOM message contains non-contract attachment fields")
        let providerText = blocks.compactMap { $0["text"] as? String }.joined()
        try require(providerText.contains("Native file paste fixture α") && providerText.contains("# Native drop fixture") &&
                    providerText.contains("type,value\ndom,fixture") && !providerText.contains("DOM marker"), "Provider did not resolve native file bytes")
        let imageURL = blocks.compactMap { ($0["image_url"] as? [String: String])?["url"] }.first ?? ""
        try require(imageURL.hasPrefix("data:image/png;base64,"), "Provider TIFF-to-PNG image block missing")
        try require(wrapper.requests[0].url?.absoluteString == "https://attachment-check.invalid/v1/chat/completions" &&
                    wrapper.requests[0].value(forHTTPHeaderField: "Authorization") == nil, "Request used non-fixture configuration")
        try await checkJS(wrapper, "pendingAttachments.length === 0 && document.querySelectorAll('.sent-attachments .attachment').length === 5 && !JSON.stringify(messages).includes('base64')", "Sent UI/history retains raw file data or loses chips")

        _ = try await js(wrapper, "sendText('Follow up', []);true")
        try await wait("history send") { wrapper.requests.count == 2 }
        guard let historyData = wrapper.requests[1].httpBody,
              let history = try JSONSerialization.jsonObject(with: historyData) as? [String: Any],
              let historyMessages = history["messages"] as? [[String: Any]],
              let firstBlocks = historyMessages.first?["content"] as? [[String: Any]] else { throw BridgeFailure("History attachment payload missing") }
        try require(NSArray(array: firstBlocks).isEqual(to: blocks), "Historical attachments changed or disappeared")
        try await checkJS(wrapper, "bridgeLog.errors.length === 0 && bridgeLog.events.join(',') === 'begin,receive,end,begin,receive,end,begin,receive,end,begin,receive,end'", "Import callbacks reported errors or raced completion")

        // Seed the capture path with fixture pixels; never request screen or microphone access.
        let screenshot = try AttachmentImporter.decode(tiff, name: "Screenshot.png")
        wrapper.importAttachments(capture: true) { _, _ in [screenshot] }
        try await wait("pending capture fixture") { try await js(wrapper, "bridgeLog.received.length === 6 && !attachmentImporting") as? Bool == true }
        wrapper.isRecording = true
        _ = try await js(wrapper, "window.webkit.messageHandlers.stopRecording.postMessage({});true")
        try await wait("fixture recorder completion") { try await js(wrapper, "bridgeLog.transcriptions.length === 1") as? Bool == true }
        let oldRecordingCompletion = wrapper.recorder.onDone
        var clearedRecordingCompleted = false
        wrapper.recorder.onDone = { _ in clearedRecordingCompleted = true }
        wrapper.isRecording = true

        let session = URLSession(configuration: .ephemeral)
        // A suspended task cannot send a request; clear must still cancel the session.
        let task = session.dataTask(with: URL(string: "https://attachment-check.invalid/never-resume")!)
        defer { session.invalidateAndCancel() }
        let streamID = UUID()
        wrapper.currentStreamID = streamID
        wrapper.currentStreamSession = session
        let oldDelegate = StreamDelegate(webView: view, parser: OpenAIStreamParser()) { wrapper.currentStreamID == streamID }
        _ = try await js(wrapper, "webSearch = true;updateWebButton();true")
        try await clear(wrapper)
        try await wait("session cancellation") { task.state == .canceling || task.state == .completed }
        try require(wrapper.currentStreamID == nil && wrapper.currentStreamSession == nil,
                    "Clear did not cancel and release the active stream")
        try require(!wrapper.isRecording && wrapper.recorder.onDone == nil && !clearedRecordingCompleted,
                    "Clear transcribed the discarded recording or left it active")
        try await checkJS(wrapper, "messages.length === 0 && pendingAttachments.length === 0 && !attachmentImporting && model === 'attachment-fixture' && webSearch", "Clear lost preferences or retained old chat/import state")
        try require(UserDefaults.standard.string(forKey: "selectedModel") == "attachment-fixture" &&
                    UserDefaults.standard.bool(forKey: "alwaysOnTop") == false, "Clear changed saved preferences")
        _ = try await js(wrapper, "window.endsBeforeLate = bridgeLog.ends.length;window.tokensBeforeLate = bridgeLog.tokens.length;window.transcriptionsBeforeLate = bridgeLog.transcriptions.length;true")
        oldRecordingCompletion?(nil)
        oldDelegate.urlSession(session, dataTask: task, didReceive: Data("data: {\"choices\":[{\"delta\":{\"content\":\"stale stream\"}}]}\n\n".utf8))
        oldDelegate.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        // Drain callbacks already enqueued on the main queue before inspecting WebKit.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        try await checkJS(wrapper, "bridgeLog.ends.length === endsBeforeLate && bridgeLog.tokens.length === tokensBeforeLate && bridgeLog.transcriptions.length === transcriptionsBeforeLate", "Old stream/recording completion reached the cleared page")

        let requestsBeforeClear = wrapper.requests.count
        for id in ids + [screenshot.id] {
            wrapper.streamResponse(messages: [["role": "user", "content": "Old attachment", "attachments": [id]]], model: "attachment-fixture")
            try require(wrapper.requests.count == requestsBeforeClear, "Clear retained a historical/pending attachment ID")
            try await checkJS(wrapper, "bridgeLog.tokens.at(-1).includes('attachment is missing')", "Old attachment rejected for an unrelated reason")
        }
        _ = try await js(wrapper, "window.webkit.messageHandlers.sendMessage.postMessage({messages:[{role:'user',content:'Old screenshot'}],model:'attachment-fixture',screenshot:true});true")
        try await wait("legacy screenshot validation") { wrapper.bridgeMessages.count == 3 }
        try require(wrapper.requests.count == requestsBeforeClear, "Clear retained the legacy screenshot reference")
        try await checkJS(wrapper, "bridgeLog.tokens.at(-1).includes('screenshot is missing')", "Legacy screenshot rejected for an unrelated reason")

        // Block work, clear, then block a NEW import while the old completion drains.
        // Both success and failure must be silent, including the capture-specific callbacks.
        for (capture, fails, quickID) in [(false, false, nil), (true, false, nil), (true, true, nil),
                                         (true, false, "stale-quick"), (true, true, "stale-quick")] as [(Bool, Bool, String?)] {
            try await clear(wrapper)
            let oldGate = DispatchSemaphore(value: 0), newGate = DispatchSemaphore(value: 0)
            defer { oldGate.signal(); newGate.signal() }
            let stale = try AttachmentImporter.decode(capture ? tiff : Data("Discarded import".utf8), name: capture ? "Stale.png" : "stale.txt")
            let fresh = try AttachmentImporter.decode(Data("Fresh import".utf8), name: "fresh.txt")
            var oldStarted = false, newStarted = false
            wrapper.importAttachments(capture: capture, quickCaptureID: quickID) { _, _ in
                DispatchQueue.main.async { oldStarted = true }
                guard oldGate.wait(timeout: .now() + 20) == .success else { throw BridgeFailure("Old import gate timeout") }
                if fails { throw AttachmentError("Discarded capture failure") }
                return [stale]
            }
            try await wait("old import started") { oldStarted }
            try await clear(wrapper)
            _ = try await js(wrapper, "window.receivedBeforeStale = bridgeLog.received.length;window.errorsBeforeStale = bridgeLog.errors.length;window.quickBeforeStale = bridgeLog.quickReady.length;window.quickErrorsBeforeStale = bridgeLog.quickErrors.length;window.screenshotErrorsBeforeStale = bridgeLog.screenshotErrors.length;true")
            wrapper.importAttachments { bytes, count in
                DispatchQueue.main.async { newStarted = true }
                guard newGate.wait(timeout: .now() + 20) == .success else { throw BridgeFailure("New import gate timeout") }
                guard bytes == AttachmentLimits.sessionBytes, count == AttachmentLimits.sessionCount else {
                    throw BridgeFailure("Clear did not restore attachment budgets")
                }
                return [fresh]
            }
            oldGate.signal()
            try await wait("stale completion drained before new import") { newStarted }
            try await checkJS(wrapper, "attachmentImporting && pendingAttachments.length === 0 && bridgeLog.received.length === receivedBeforeStale && bridgeLog.errors.length === errorsBeforeStale && bridgeLog.quickReady.length === quickBeforeStale && bridgeLog.quickErrors.length === quickErrorsBeforeStale && bridgeLog.screenshotErrors.length === screenshotErrorsBeforeStale", "Stale completion reattached content, reported an error, or finished a new import")
            let requestCount = wrapper.requests.count
            wrapper.streamResponse(messages: [["role": "user", "content": "Blocked during import"]], model: "attachment-fixture")
            try require(wrapper.requests.count == requestCount, "Stale completion unlocked native sending during a new import")
            try await checkJS(wrapper, "bridgeLog.tokens.at(-1).includes('Wait for attachment import')", "New import was blocked for an unrelated reason")
            newGate.signal()
            try await wait("fresh import completion") { try await js(wrapper, "!attachmentImporting && bridgeLog.received.length === receivedBeforeStale + 1") as? Bool == true }
            wrapper.streamResponse(messages: [["role": "user", "content": "Stale ID", "attachments": [stale.id]]], model: "attachment-fixture")
            try require(wrapper.requests.count == requestCount, "Stale completion inserted an attachment into the new store")
            try await checkJS(wrapper, "pendingAttachments.length === 1 && attachmentMetadata.get(pendingAttachments[0]).name === 'fresh.txt'", "New import failed after discarding an old completion")
        }

        let messagesBeforeFreshSend = wrapper.bridgeMessages.count
        _ = try await js(wrapper, "webSearch=false;sendText('New conversation');true")
        try await wait("fresh conversation request") { wrapper.requests.count == requestsBeforeClear + 1 }
        try require(wrapper.bridgeMessages.count == messagesBeforeFreshSend + 1, "New conversation sent more than once")
        guard let freshMessages = wrapper.bridgeMessages.last?["messages"] as? [[String: Any]],
              let freshData = wrapper.requests.last?.httpBody,
              let freshPayload = try JSONSerialization.jsonObject(with: freshData) as? [String: Any],
              let freshPayloadMessages = freshPayload["messages"] as? [[String: Any]] else { throw BridgeFailure("Missing fresh-chat payload") }
        try require(freshMessages.count == 1 && freshMessages[0]["content"] as? String == "New conversation" && freshPayloadMessages.count == 1,
                    "New conversation inherited cleared history")
        try require(String(decoding: freshData, as: UTF8.self).contains("Fresh import"), "New conversation failed to resolve its fresh attachment")
        try await checkQuickCapture(wrapper, pixels: screenshot.bytes)
        try await checkIndependentSearch(wrapper)
        try require(wrapper.loadCalls == 1, "Clear tried to reload the entire chat page")
        try require(wrapper.unexpectedCalls.isEmpty, "Unexpected side-effect bridge call")
        try require(wrapper.view.window == nil, "Check unexpectedly created a window")
        print("Attachment bridge check passed: real WKWebViewWrapper + ChatHTML; named file-URL/TIFF pasteboards, text pass-through, mocked native drop, DOM drop routing, picker button bridge, metadata-only attachment send, native provider payload/history; clear-chat stream cancellation, discarded recording callbacks, historical/pending attachment release, legacy screenshot reset, stale import/capture/quickcapture success and failure, new-import isolation, fresh budgets/history/send; quickcapture ID validation, permission/error isolation, begin/ready/end, metadata-only stored image, fail-closed invalid results and retained bytes without a readiness callback. No general/drag pasteboard access, desktop capture, visible window, preferences writes or network requests.")
    }

    @MainActor private static func checkIndependentSearch(_ wrapper: FixtureWrapper) async throws {
        try await clear(wrapper)
        let engineHTML = Data("<html><body><div class='result'><a class='result__a' href='https://evidence.example/article'>Evidence title</a><p class='result__snippet'>A search snippet.</p></div></body></html>".utf8)
        let pageHTML = Data("<html><body><main><p>Retrieved page evidence.</p></main></body></html>".utf8)
        var queries: [String] = []
        wrapper.webSearchService = WebSearchService { url in
            if url.host == "html.duckduckgo.com" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
                await MainActor.run { queries.append(query) }
                return WebSearchPage(data: engineHTML, url: url, mimeType: "text/html")
            }
            return WebSearchPage(data: pageHTML, url: url, mimeType: "text/html")
        }
        let privateFile = try AttachmentImporter.decode(Data("Private attachment fixture".utf8), name: "private.txt")
        wrapper.importAttachments { _, _ in [privateFile] }
        try await wait("search attachment import") { try await js(wrapper, "!attachmentImporting") as? Bool == true }
        for (backend, path) in [("openai", "/chat/completions"), ("openrouter", "/chat/completions"), ("anthropic", "/messages"), ("ollama", "/api/chat")] {
            try BackendConfig.save(BackendConfig(type: BackendType(rawValue: backend)!, url: "https://attachment-check.invalid/v1", apiKey: ""))
            let before = wrapper.requests.count
            wrapper.streamResponse(messages: [
                ["role": "user", "content": "Private earlier question"],
                ["role": "assistant", "content": "Private earlier response"],
                ["role": "user", "content": "Public question", "attachments": [privateFile.id]]
            ], model: "attachment-fixture", webSearch: true)
            try await wait("independent search: " + backend) { wrapper.requests.count == before + 1 }
            let request = wrapper.requests.last!
            let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let json = String(decoding: request.httpBody!, as: UTF8.self)
            try require(request.url!.path.hasSuffix(path), "Web search used the wrong model API for " + backend)
            try require(payload["tools"] == nil && payload["tool_choice"] == nil && payload["input"] == nil,
                        "Independent search still requested a hosted search tool")
            try require(json.contains("Retrieved page evidence.") && json.contains("Private attachment fixture") && json.contains("Private earlier question"),
                        "Web search lost evidence, attachment content or conversation history")
            try require(wrapper.streamParsers.last?.sources.first?["url"] == "https://evidence.example/article", "Actual search sources did not reach the stream")
            try require(wrapper.streamParsers.last?.isSSE == (backend != "ollama"), "Search changed the stream framing")
        }
        try require(queries == Array(repeating: "Public question", count: 4), "Search leaked history or attachments to the search engine")
        // Web off must skip retrieval entirely.
        let beforePlain = wrapper.requests.count
        wrapper.streamResponse(messages: [["role": "user", "content": "Offline question"]], model: "attachment-fixture")
        try require(wrapper.requests.count == beforePlain + 1 && queries.count == 4 && wrapper.streamParsers.last?.sources.isEmpty == true,
                    "Web off performed retrieval or retained stale sources")

        // Search failure never reaches the model. No silent ungrounded fallback.
        let beforeFailure = wrapper.requests.count
        wrapper.webSearchService = WebSearchService { _ in throw WebSearchError("Search fixture unavailable") }
        wrapper.streamResponse(messages: [["role": "user", "content": "Fail search"]], model: "attachment-fixture", webSearch: true)
        try await wait("search error visible") { try await js(wrapper, "bridgeLog.tokens.includes('Search fixture unavailable')") as? Bool == true }
        try require(wrapper.requests.count == beforeFailure, "Failed search made an ungrounded model call")

        // A late result after Stop, New chat or a superseding send must never start a stream.
        for action in ["stop", "clear", "supersede"] {
            var continuation: CheckedContinuation<WebSearchPage, Error>?
            wrapper.webSearchService = WebSearchService { url in
                try await withCheckedThrowingContinuation { next in
                    Task { @MainActor in continuation = next }
                }
            }
            let before = wrapper.requests.count
            wrapper.streamResponse(messages: [["role": "user", "content": "Delayed search"]], model: "attachment-fixture", webSearch: true)
            try await wait("delayed search started") { continuation != nil }
            if action == "stop" {
                _ = try await js(wrapper, "window.webkit.messageHandlers.stopStream.postMessage({});true")
                try await wait("stop clears search generation") { wrapper.currentStreamID == nil }
            } else if action == "clear" { wrapper.clearChat() }
            else { wrapper.streamResponse(messages: [["role": "user", "content": "Replacement"]], model: "attachment-fixture") }
            continuation!.resume(returning: WebSearchPage(data: engineHTML, url: URL(string: "https://html.duckduckgo.com/html/")!, mimeType: "text/html"))
            try await Task.sleep(nanoseconds: 50_000_000)
            try require(wrapper.requests.count == before + (action == "supersede" ? 1 : 0), "Late cancelled search started a model request")
        }
        print("Independent search bridge passed: all four backends, attachments/history, source propagation, Web off, failure and Stop/clear/supersede races")
    }

    @MainActor private static func checkQuickCapture(_ wrapper: FixtureWrapper, pixels: Data) async throws {
        try await clear(wrapper)
        wrapper.capturePixels = pixels.base64EncodedString()
        let requests = wrapper.requests.count, sends = wrapper.bridgeMessages.count
        // Observe native routing without simulating the UI's separate decision to auto-send.
        _ = try await js(wrapper, #"window.onQuickCaptureReady = function(files, requestID) { bridgeLog.events.push('ready'); bridgeLog.quickReady.push({files, requestID, importing: attachmentImporting}); };window.onQuickCaptureError = function(message, requestID, permissionRequired) { bridgeLog.quickErrors.push({message, requestID, permissionRequired}); };window.quickEventsStart = bridgeLog.events.length;window.quickReceivedStart = bridgeLog.received.length;true"#)
        let id = "quick-'\"\\\n-fixture"
        _ = try await js(wrapper, "window.webkit.messageHandlers.quickCapture.postMessage({requestID:\(jsonString([id]))[0]});true")
        try await wait("quickcapture ready/end") { try await js(wrapper, "bridgeLog.quickReady.length === 1 && !attachmentImporting") as? Bool == true }
        try await checkJS(wrapper, #"bridgeLog.events.slice(quickEventsStart).join(',') === 'begin,ready,end' && bridgeLog.quickReady[0].importing && bridgeLog.received.length === quickReceivedStart && pendingAttachments.length === 0 && bridgeLog.quickReady[0].files.length === 1 && Object.keys(bridgeLog.quickReady[0].files[0]).sort().join(',') === 'id,kind,name,size' && bridgeLog.quickReady[0].files[0].kind === 'image' && !JSON.stringify(bridgeLog.quickReady[0].files).includes('base64')"#, "Quickcapture callback ordering or metadata contract")
        try await checkJS(wrapper, "bridgeLog.quickReady[0].requestID === \(jsonString([id]))[0]", "Quickcapture request ID escaped incorrectly")
        try require(wrapper.captureCalls == 1 && wrapper.capturePermissionRequests == 0 && wrapper.requests.count == requests && wrapper.bridgeMessages.count == sends,
                    "Native quickcapture sent a message or requested fixture permission")
        guard let fileID = try await js(wrapper, "bridgeLog.quickReady[0].files[0].id") as? String else { throw BridgeFailure("Quickcapture file ID missing") }
        wrapper.streamResponse(messages: [["role": "user", "content": "Fixture lookup", "attachments": [fileID]]], model: "attachment-fixture")
        try require(wrapper.requests.count == requests + 1, "Quickcapture metadata did not resolve in the regular payload builder")
        guard let body = wrapper.requests.last?.httpBody,
              let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              let messages = payload["messages"] as? [[String: Any]],
              let blocks = messages.last?["content"] as? [[String: Any]],
              let image = blocks.first(where: { $0["type"] as? String == "image_url" })?["image_url"] as? [String: String] else {
            throw BridgeFailure("Quickcapture image payload missing")
        }
        try require(image["url"] == "data:image/png;base64," + pixels.base64EncodedString(), "Quickcapture payload changed or lost native pixels")

        let invalidBodies: [Any] = [[:], ["requestID": NSNull()], ["requestID": 1], ["requestID": ""],
                                    ["requestID": " \n\t"], ["requestID": String(repeating: "x", count: 81)],
                                    ["requestID": String(repeating: "😀", count: 41)], "not an object"]
        for body in invalidBodies {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: body, options: .fragmentsAllowed), as: UTF8.self)
            _ = try await js(wrapper, "window.webkit.messageHandlers.quickCapture.postMessage(\(json));true")
        }
        try await wait("invalid quickcapture IDs") { try await js(wrapper, "bridgeLog.quickErrors.length === \(invalidBodies.count)") as? Bool == true }
        try require(wrapper.captureCalls == 1, "Invalid quickcapture ID reached screen capture")
        try await checkJS(wrapper, "bridgeLog.quickErrors.every(e => typeof e.message === 'string' && e.message.length < 256 && e.requestID.length <= 80 && e.permissionRequired === false) && bridgeLog.quickReady.length === 1", "Invalid ID did not produce a bounded quickcapture error")

        wrapper.captureAllowed = false
        _ = try await js(wrapper, "window.quickNormalErrors = bridgeLog.errors.length;window.quickScreenshotErrors = bridgeLog.screenshotErrors.length;window.quickEventsStart = bridgeLog.events.length;window.webkit.messageHandlers.quickCapture.postMessage({requestID:'denied'});true")
        try await wait("quickcapture permission error") { wrapper.capturePermissionRequests == 1 }
        try await checkJS(wrapper, "bridgeLog.quickErrors.at(-1).requestID === 'denied' && bridgeLog.quickErrors.at(-1).permissionRequired === true && bridgeLog.events.length === quickEventsStart && bridgeLog.errors.length === quickNormalErrors && bridgeLog.screenshotErrors.length === quickScreenshotErrors", "Quickcapture permission error used ordinary callbacks or began an import")
        _ = try await js(wrapper, "window.webkit.messageHandlers.captureScreen.postMessage({});true")
        try await wait("ordinary capture permission error") { wrapper.capturePermissionRequests == 2 }
        try await checkJS(wrapper, "bridgeLog.screenshotErrors.at(-1) === true && bridgeLog.errors.length === quickNormalErrors", "Ordinary capture permission behavior changed")
        wrapper.captureAllowed = true

        for captured in [nil, "not-base64", Data("Not a screenshot".utf8).base64EncodedString()] as [String?] {
            wrapper.capturePixels = captured
            _ = try await js(wrapper, "window.quickErrorsStart = bridgeLog.quickErrors.length;window.quickEventsStart = bridgeLog.events.length;window.webkit.messageHandlers.quickCapture.postMessage({requestID:'failed'});true")
            try await wait("failed quickcapture import") { try await js(wrapper, "bridgeLog.quickErrors.length === quickErrorsStart + 1 && !attachmentImporting") as? Bool == true }
            try await checkJS(wrapper, "bridgeLog.events.slice(quickEventsStart).join(',') === 'begin,end' && bridgeLog.quickErrors.at(-1).requestID === 'failed' && bridgeLog.quickErrors.at(-1).permissionRequired === false && bridgeLog.quickReady.length === 1 && bridgeLog.received.length === quickReceivedStart && bridgeLog.errors.length === quickNormalErrors && bridgeLog.screenshotErrors.length === quickScreenshotErrors + 1", "Quickcapture failure leaked into ordinary routing or ready callback")
        }

        let valid = try AttachmentImporter.decode(pixels, name: "Fixture.png")
        let text = try AttachmentImporter.decode(Data("invalid capture".utf8), name: "text.txt")
        let corrupt = ChatAttachment(id: UUID().uuidString, name: "Bad.png", size: 3, kind: .image, bytes: Data([1, 2, 3]), text: nil, preview: nil)
        for result in [[], [text], [valid, valid], [corrupt]] {
            _ = try await js(wrapper, "window.quickErrorsStart = bridgeLog.quickErrors.length;true")
            wrapper.importAttachments(capture: true, quickCaptureID: "invalid-result") { _, _ in result }
            try await wait("fail-closed quickcapture result") { try await js(wrapper, "bridgeLog.quickErrors.length === quickErrorsStart + 1 && !attachmentImporting") as? Bool == true }
            try await checkJS(wrapper, "bridgeLog.quickReady.length === 1 && bridgeLog.quickErrors.at(-1).requestID === 'invalid-result'", "Invalid capture result was accepted")
        }

        wrapper.capturePixels = nil
        _ = try await js(wrapper, "window.quickErrorsStart = bridgeLog.quickErrors.length;window.normalErrorsStart = bridgeLog.errors.length;window.screenshotErrorsStart = bridgeLog.screenshotErrors.length;window.webkit.messageHandlers.captureScreen.postMessage({});true")
        try await wait("ordinary capture import error") { try await js(wrapper, "bridgeLog.errors.length === normalErrorsStart + 1 && !attachmentImporting") as? Bool == true }
        try await checkJS(wrapper, "bridgeLog.screenshotErrors.length === screenshotErrorsStart + 1 && bridgeLog.screenshotErrors.at(-1) === false && bridgeLog.quickErrors.length === quickErrorsStart", "Ordinary failed capture callbacks changed")

        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        var started = false
        wrapper.importAttachments { _, _ in
            DispatchQueue.main.async { started = true }
            guard gate.wait(timeout: .now() + 20) == .success else { throw BridgeFailure("Quickcapture busy fixture timeout") }
            return [valid]
        }
        try await wait("busy import fixture") { started }
        _ = try await js(wrapper, "window.quickErrorsStart = bridgeLog.quickErrors.length;window.quickEventsStart = bridgeLog.events.length;window.webkit.messageHandlers.quickCapture.postMessage({requestID:'busy'});true")
        try await wait("quickcapture busy rejection") { try await js(wrapper, "bridgeLog.quickErrors.length === quickErrorsStart + 1") as? Bool == true }
        try await checkJS(wrapper, "attachmentImporting && bridgeLog.events.length === quickEventsStart && bridgeLog.quickErrors.at(-1).requestID === 'busy' && bridgeLog.quickErrors.at(-1).permissionRequired === false", "Busy quickcapture unlocked or restarted the active import")
        gate.signal()
        try await wait("busy import finish") { try await js(wrapper, "!attachmentImporting") as? Bool == true }
        try require(wrapper.requests.count == requests + 1 && wrapper.bridgeMessages.count == sends,
                    "Quickcapture rejection/failure initiated a backend request or sendMessage")

        // An absent/throwing callback must never delete the successfully imported native bytes.
        for callback in ["window.onQuickCaptureReady = undefined", "window.onQuickCaptureReady = function() { throw new Error('fixture callback failure'); }"] {
            let retained = try AttachmentImporter.decode(pixels, name: "Retained.png")
            _ = try await js(wrapper, callback + ";window.quickEventsStart = bridgeLog.events.length;true")
            wrapper.importAttachments(capture: true, quickCaptureID: "retained") { _, _ in [retained] }
            try await wait("retained quickcapture end") { try await js(wrapper, "bridgeLog.events.length >= quickEventsStart + 2 && !attachmentImporting") as? Bool == true }
            let before = wrapper.requests.count
            wrapper.streamResponse(messages: [["role": "user", "content": "Retained fixture", "attachments": [retained.id]]], model: "attachment-fixture")
            try require(wrapper.requests.count == before + 1, "Readiness callback failure silently deleted the attachment")
        }
        try require(wrapper.bridgeMessages.count == sends, "Native quickcapture posted an automatic sendMessage")
        // Exercise the real button -> fixture capture -> native store -> automatic request path.
        _ = try await js(wrapper, "window.onQuickCaptureReady=originalQuickReady;window.onQuickCaptureError=originalQuickError;true")
        try await clear(wrapper)
        wrapper.capturePixels = pixels.base64EncodedString()
        let draft = try AttachmentImporter.decode(Data("Unsent document".utf8), name: "draft.txt")
        wrapper.importAttachments { _, _ in [draft] }
        try await wait("quickcapture draft prepared") { try await js(wrapper, "!attachmentImporting && pendingAttachments.length === 1") as? Bool == true }
        let beforeAuto = wrapper.requests.count
        _ = try await js(wrapper, "setScreenshotPrompt('Describe fixture image');input.value='Unsent draft';document.getElementById('quick-capture-btn').click();true")
        try await wait("button-driven quickcapture auto-send") { wrapper.requests.count == beforeAuto + 1 }
        try await wait("quickcapture fixture response finished") { try await js(wrapper, "!busy && !isQuickCapturePending()") as? Bool == true }
        try await checkJS(wrapper, "messages.filter(m=>m.role==='user').length === 1 && messages[0].content === 'Describe fixture image' && messages[0].attachments.length === 1 && !messages[0].attachments.includes(pendingAttachments[0]) && input.value === 'Unsent draft' && pendingAttachments.length === 1", "Native Quickcapture consumed draft or failed to auto-send")
        guard let autoData = wrapper.requests.last?.httpBody,
              let autoPayload = try JSONSerialization.jsonObject(with: autoData) as? [String: Any],
              let autoMessages = autoPayload["messages"] as? [[String: Any]],
              let autoBlocks = autoMessages.last?["content"] as? [[String: Any]] else { throw BridgeFailure("Automatic screenshot payload missing") }
        try require(autoBlocks.compactMap { ($0["image_url"] as? [String: String])?["url"] }.first == "data:image/png;base64," + pixels.base64EncodedString(), "Auto-send lost captured pixels")
        try require(!String(decoding: autoData, as: UTF8.self).contains("Unsent"), "Auto-send included draft content")
    }
}
