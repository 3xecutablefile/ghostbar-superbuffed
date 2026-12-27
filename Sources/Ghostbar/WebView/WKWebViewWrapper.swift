import WebKit
import AVFoundation

struct ChatUISettings: Equatable {
    private(set) var textScale: Double = 1
    private(set) var appearance = "system"
    private(set) var sendWithCommand = false

    init() {}

    init?(message: Any) {
        guard let values = message as? [String: Any],
              let scale = Self.validScale(values["textScale"]),
              let appearance = Self.validAppearance(values["appearance"]),
              let sendWithCommand = Self.validBool(values["sendWithCommand"]) else { return nil }
        self.textScale = scale
        self.appearance = appearance
        self.sendWithCommand = sendWithCommand
    }

    init(defaults: UserDefaults) {
        textScale = Self.validScale(defaults.object(forKey: "uiTextScale")) ?? 1
        appearance = Self.validAppearance(defaults.object(forKey: "uiAppearance")) ?? "system"
        sendWithCommand = Self.validBool(defaults.object(forKey: "uiSendWithCommand")) ?? false
    }

    private static func validScale(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, (0.85...2).contains(number.doubleValue) else { return nil }
        return number.doubleValue
    }

    private static func validAppearance(_ value: Any?) -> String? {
        guard let value = value as? String, ["system", "light", "dark"].contains(value) else { return nil }
        return value
    }

    private static func validBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    func save(to defaults: UserDefaults) {
        // CFPreferences considers true == 1; replace corrupt equal-valued types before setting.
        if Self.validScale(defaults.object(forKey: "uiTextScale")) == nil { defaults.removeObject(forKey: "uiTextScale") }
        if Self.validBool(defaults.object(forKey: "uiSendWithCommand")) == nil { defaults.removeObject(forKey: "uiSendWithCommand") }
        defaults.set(textScale, forKey: "uiTextScale")
        defaults.set(appearance, forKey: "uiAppearance")
        defaults.set(sendWithCommand, forKey: "uiSendWithCommand")
    }

    var json: String {
        // Fixed keys and validated primitive values always form a JSON object.
        let values: [String: Any] = ["textScale": textScale, "appearance": appearance, "sendWithCommand": sendWithCommand]
        return String(decoding: try! JSONSerialization.data(withJSONObject: values), as: UTF8.self)
    }

    var nativeAppearance: NSAppearance? {
        switch appearance {
        case "light": return NSAppearance(named: .aqua)
        case "dark": return NSAppearance(named: .darkAqua)
        default: return nil
        }
    }
}

final class AttachmentWebView: WKWebView {
    var importPasteboard: ((NSPasteboard) -> Bool)?

    override init(frame: NSRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:configuration:)") }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
           let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self),
           importPasteboard?(.general) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    @objc func paste(_ sender: Any?) {
        if importPasteboard?(.general) != true {
            // WKContentView owns ordinary text paste and its undo/selection behavior.
            if let responder = window?.firstResponder, responder !== self, responder.responds(to: #selector(paste(_:))) {
                _ = responder.perform(#selector(paste(_:)), with: sender)
            }
        }
    }

    private func hasAttachments(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasAttachments(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasAttachments(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hasAttachments(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if hasAttachments(sender.draggingPasteboard) { return importPasteboard?(sender.draggingPasteboard) ?? false }
        return super.performDragOperation(sender)
    }
}

class WKWebViewWrapper: NSObject, WKScriptMessageHandler {
    var onHideRequest: (() -> Void)?
    var onSpatialQuery: ((String) async -> String)?
    let view: WKWebView
    let recorder = AudioRecorder()
    var isRecording = false
    var currentStreamSession: URLSession?
    var currentStreamID: UUID?
    private var currentSearchTask: Task<Void, Never>?
    private var currentOpenCodeTask: Task<Void, Never>?
    private var openCodeModelTask: Task<Void, Never>?
    var openCodeService = OpenCodeService()
    var webSearchService = WebSearchService()
    private var chatGeneration = UUID()
    private var attachmentStore = ChatAttachmentStore()
    private let attachmentQueue = DispatchQueue(label: "Ghostbar.attachments", qos: .userInitiated)
    private var attachmentImporting = false
    private var legacyScreenshotID: String?
    private var modelLoadID = UUID()
    private var modelLoadTask: URLSessionDataTask?
    private var availableModels = Set<String>()
    private let uiDefaults: UserDefaults
    private var accessibilityObserver: NSObjectProtocol?
    private var uiReady = false
    var onSystemAccessibilityChange: ((Bool) -> Void)?

    init(frame: NSRect = .zero, defaults: UserDefaults = .standard) {
        uiDefaults = defaults
        let config = WKWebViewConfiguration()
        let cc = WKUserContentController()
        config.userContentController = cc
        view = AttachmentWebView(frame: frame, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        super.init()
        (view as? AttachmentWebView)?.importPasteboard = { [weak self] pasteboard in self?.pasteAttachments(pasteboard) ?? false }
        // WebKit's private content view can consume context-menu paste/drop before the NSView responder.
        // This fallback only signals native pasteboards; JS never reads file contents.
        cc.addUserScript(WKUserScript(source: """
        document.addEventListener('paste', function(event) {
          if (!event.clipboardData || !Array.from(event.clipboardData.types).includes('Files')) return;
          event.preventDefault(); event.stopImmediatePropagation();
          window.webkit.messageHandlers.pasteAttachments.postMessage({});
        }, true);
        document.addEventListener('dragover', function(event) {
          if (event.dataTransfer && Array.from(event.dataTransfer.types).includes('Files')) event.preventDefault();
        }, true);
        document.addEventListener('drop', function(event) {
          if (!event.dataTransfer || !Array.from(event.dataTransfer.types).includes('Files')) return;
          event.preventDefault(); event.stopImmediatePropagation();
          window.webkit.messageHandlers.dropAttachments.postMessage({});
        }, true);
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        for name in ["sendMessage","loadModels","startRecording","stopRecording","stopStream","clearChat","checkWhisper","closeWindow","captureScreen","quickCapture","clearScreenshot","initModel","openSettings","openSource","openCaptureSettings","setAlwaysOnTop","saveModel","pickAttachments","pasteAttachments","dropAttachments","removeAttachment","copyText","saveUISettings","dragWindow","previewAttachment"] {
            cc.add(self, name: name)
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.sendSystemAccessibility() }
        loadHTML()
    }

    deinit {
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        switch message.name {
        case "sendMessage":
            guard !attachmentImporting else { failStream("Wait for attachment import to finish before sending."); return }
            guard let body = message.body as? [String: Any],
                  var messages = body["messages"] as? [[String: Any]],
                  let model = body["model"] as? String,
                  body["webSearch"] == nil || body["webSearch"] is Bool else { failStream("Invalid chat request."); return }
            if body["screenshot"] as? Bool == true, let index = messages.indices.last,
               messages[index]["attachments"] == nil {
                guard let id = legacyScreenshotID else { failStream("The screenshot is missing. Capture it again."); return }
                messages[index]["attachments"] = [id]
            }
            let webSearch = body["webSearch"] as? Bool ?? false
            if let query = Self.lastUserText(messages), SpatialQuery.isSpatial(query) {
                streamSpatialHighlight(query)
                return
            }
            streamResponse(messages: messages, model: model, webSearch: webSearch)
        case "pickAttachments": pickAttachments()
        case "pasteAttachments": _ = pasteAttachments(.general)
        case "dropAttachments":
            if !pasteAttachments(NSPasteboard(name: .drag)) { attachmentError("The dropped files are no longer available. Try the Attach Files picker.") }
        case "copyText":
            var copied = false
            if let text = message.body as? String, text.utf8.count <= 8 * 1024 * 1024 {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            }
            view.evaluateJavaScript("window.onCopyResult?.(\(copied))", completionHandler: nil)
        case "removeAttachment":
            do {
                guard let id = message.body as? String else { throw AttachmentError("Invalid attachment ID.") }
                try attachmentStore.removePending(id)
            } catch { attachmentError(error.localizedDescription) }
        case "previewAttachment":
            guard let id = message.body as? String else { attachmentError("Invalid attachment ID."); return }
            previewAttachment(id)
        case "dragWindow":
            (view.window as? MovableWindow)?.dragFromHeader()
        case "saveUISettings":
            guard let settings = ChatUISettings(message: message.body) else { return }
            settings.save(to: uiDefaults)
            applyUIAppearance()
            sendUISettings()
        case "openSource":
            guard let raw = message.body as? String, let url = URL(string: raw),
                  let host = url.host, !host.isEmpty,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return }
            NSWorkspace.shared.open(url)
        case "captureScreen":
            captureScreenshot()
        case "quickCapture":
            quickCapture(message.body)
        case "openCaptureSettings":
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case "clearScreenshot":
            if let id = legacyScreenshotID { try? attachmentStore.removePending(id) }
            legacyScreenshotID = nil
        case "initModel":
            uiReady = true
            sendUISettings()
            sendSystemAccessibility()
            sendSavedModel()
            sendAlwaysOnTop()
            sendGlobalShortcutStatus()
            sendShortcut()
            sendCaptureShortcut()
            sendScreenshotPrompt()
        case "loadModels":   fetchModels()
        case "saveModel":
            guard let model = message.body as? String, availableModels.contains(model) else { return }
            uiDefaults.set(model, forKey: BackendConfig.storage.nonSecretConfig.selectedModelKey)
        case "checkWhisper": checkWhisperInstall()
        case "startRecording":
            guard !isRecording else { return }
            requestMicAndRecord()
        case "closeWindow":
            DispatchQueue.main.async {
                if let hide = self.onHideRequest { hide() }
                else { self.view.window?.orderOut(nil) }
            }
        case "openSettings":
            DispatchQueue.main.async {
                (NSApp.delegate as? AppDelegate)?.configureBackend()
            }
        case "setAlwaysOnTop":
            guard let enabled = message.body as? Bool else { return }
            (NSApp.delegate as? AppDelegate)?.chatWindow?.setAlwaysOnTop(enabled)
        case "stopStream":
            cancelResponse()
        case "clearChat": clearChat()
        case "stopRecording":
            guard isRecording else { return }
            isRecording = false
            let generation = chatGeneration
            recorder.onDone = { [weak self] url in
                DispatchQueue.main.async {
                    guard let self, self.chatGeneration == generation else { return }
                    guard let url else {
                        self.view.evaluateJavaScript("onTranscription(null)", completionHandler: nil)
                        return
                    }
                    self.view.evaluateJavaScript("onTranscribing()", completionHandler: nil)
                    transcribe(audioURL: url) { [weak self] text in
                        DispatchQueue.main.async {
                            guard let self, self.chatGeneration == generation else { return }
                            let value = text.map { jsonString([$0]) + "[0]" } ?? "null"
                            self.view.evaluateJavaScript("onTranscription(\(value))", completionHandler: nil)
                        }
                    }
                }
            }
            recorder.stop()
        default: break
        }
    }

    func clearChat() {
        chatGeneration = UUID()
        cancelResponse()
        attachmentStore = ChatAttachmentStore()
        legacyScreenshotID = nil
        finishAttachmentImport()
        recorder.onDone = nil
        if isRecording { recorder.stop() }
        isRecording = false
    }

    func cancelResponse() {
        currentStreamID = nil
        currentSearchTask?.cancel()
        currentSearchTask = nil
        currentOpenCodeTask?.cancel()
        currentOpenCodeTask = nil
        currentStreamSession?.invalidateAndCancel()
        currentStreamSession = nil
    }

    private func attachmentError(_ message: String) {
        view.evaluateJavaScript("window.onAttachmentError?.(\(jsonString([message]))[0])", completionHandler: nil)
    }

    private func quickCaptureError(_ message: String, requestID: String, permissionRequired: Bool = false) {
        let arguments = jsonString([message, String(decoding: requestID.utf16.prefix(80), as: UTF16.self)])
        view.evaluateJavaScript("window.onQuickCaptureError?.(\(arguments)[0],\(arguments)[1],\(permissionRequired))", completionHandler: nil)
    }

    func quickCapture(_ body: Any) {
        let requestID = (body as? [String: Any])?["requestID"] as? String ?? ""
        guard !requestID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, requestID.utf16.count <= 80 else {
            quickCaptureError("Quickcapture requires a request ID of 1–80 characters.", requestID: requestID)
            return
        }
        captureScreenshot(quickCaptureID: requestID)
    }

    func captureScreenshot(quickCaptureID: String? = nil,
                           preflight: () -> Bool = { CGPreflightScreenCaptureAccess() },
                           requestPermission: () -> Void = { CGRequestScreenCaptureAccess() },
                           capture: @escaping () -> String? = { captureScreenBase64() }) {
        guard !attachmentImporting else {
            if let quickCaptureID { quickCaptureError("Wait for the current attachment import.", requestID: quickCaptureID) }
            else { attachmentError("Wait for the current attachment import.") }
            return
        }
        guard preflight() else {
            requestPermission()
            if let quickCaptureID {
                quickCaptureError("Enable Screen Recording permission for Ghostbar, then try Quickcapture again.",
                                  requestID: quickCaptureID, permissionRequired: true)
            } else { view.evaluateJavaScript("onScreenshotError(true)", completionHandler: nil) }
            return
        }
        importAttachments(capture: true, quickCaptureID: quickCaptureID) { byteBudget, _ in
            guard let base64 = capture() else {
                throw AttachmentError("Screen capture failed. Check Screen Recording permission and try again.")
            }
            guard base64.utf8.count <= min(byteBudget, AttachmentLimits.fileBytes) * 4 / 3 + 4,
                  let bytes = Data(base64Encoded: base64), bytes.count <= byteBudget else {
                throw AttachmentError("The screenshot exceeds the remaining attachment allowance (32 MiB per file / 128 MiB per chat).")
            }
            return [try AttachmentImporter.decode(bytes, name: "Screenshot.png")]
        }
    }

    func previewAttachment(_ id: String) {
        guard UUID(uuidString: id) != nil, let attachment = attachmentStore.attachments[id] else {
            attachmentError("This attachment is missing. Attach it again to preview it.")
            return
        }
        guard attachment.kind == .image, !attachment.bytes.isEmpty,
              attachment.bytes.count <= AttachmentLimits.fileBytes else {
            attachmentError("Full preview is available for images up to 32 MiB.")
            return
        }
        // ponytail: imported image bytes are already normalized PNG, bounded to 2048 px.
        let generation = chatGeneration
        attachmentQueue.async { [weak self] in
            let values: [String: String] = ["id": id, "name": attachment.name, "kind": "image",
                                          "dataURL": "data:image/png;base64," + attachment.bytes.base64EncodedString()]
            guard let bytes = try? JSONSerialization.data(withJSONObject: values) else { return }
            let json = String(decoding: bytes, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self, self.chatGeneration == generation, self.attachmentStore.attachments[id] != nil else { return }
                self.view.evaluateJavaScript("window.onAttachmentPreview?.(\(json))", completionHandler: nil)
            }
        }
    }

    private func beginAttachmentImport() {
        guard !attachmentImporting else { return }
        attachmentImporting = true
        view.evaluateJavaScript("window.setAttachmentImporting?.(true)", completionHandler: nil)
    }

    private func finishAttachmentImport() {
        attachmentImporting = false
        view.evaluateJavaScript("window.setAttachmentImporting?.(false)", completionHandler: nil)
    }

    func importAttachments(capture: Bool = false, quickCaptureID: String? = nil, work: @escaping (Int, Int) throws -> [ChatAttachment]) {
        beginAttachmentImport()
        let generation = chatGeneration
        let byteBudget = attachmentStore.remainingBytes
        let countBudget = attachmentStore.remainingCount
        attachmentQueue.async { [weak self] in
            let result = Result {
                guard byteBudget > 0, countBudget > 0 else { throw AttachmentError("This chat reached its 128 MiB / 256 attachment limit.") }
                return try autoreleasepool {
                    let attachments = try work(byteBudget, countBudget)
                    if capture || quickCaptureID != nil {
                        guard attachments.count == 1, let image = attachments.first,
                              image.kind == .image, UUID(uuidString: image.id) != nil,
                              image.size > 0, image.size <= AttachmentLimits.fileBytes,
                              !image.bytes.isEmpty, image.bytes.count <= AttachmentLimits.fileBytes else {
                            throw AttachmentError("Screen capture must produce exactly one valid image.")
                        }
                        // Reuse the decoder to reject corrupt or non-image capture results before storing them.
                        guard try AttachmentImporter.decode(image.bytes, name: "Screenshot.png").kind == .image else {
                            throw AttachmentError("Screen capture must produce exactly one valid image.")
                        }
                    }
                    return attachments
                }
            }
            DispatchQueue.main.async {
                // Check before finishing too: an old result must not unlock a new import.
                guard let self, self.chatGeneration == generation else { return }
                defer { self.finishAttachmentImport() }
                do {
                    let attachments = try result.get()
                    try self.attachmentStore.insert(attachments)
                    if capture && quickCaptureID == nil { self.legacyScreenshotID = attachments.first?.id }
                    // Quickcapture transfers IDs and descriptive fields only, never image/thumbnail base64.
                    let values = attachments.map { attachment -> [String: Any] in
                        var metadata = attachment.metadata
                        if quickCaptureID != nil { metadata.removeValue(forKey: "preview") }
                        return metadata
                    }
                    let metadata = String(decoding: try JSONSerialization.data(withJSONObject: values), as: UTF8.self)
                    if let quickCaptureID {
                        self.view.evaluateJavaScript("window.onQuickCaptureReady?.(\(metadata),\(jsonString([quickCaptureID]))[0])", completionHandler: nil)
                        return
                    }
                    let fallback = capture ? "else { window.onScreenshotCaptured?.(); }" : ""
                    self.view.evaluateJavaScript("if (typeof window.receiveAttachments === 'function') { window.receiveAttachments(\(metadata)); } \(fallback)", completionHandler: nil)
                } catch {
                    if let quickCaptureID { self.quickCaptureError(error.localizedDescription, requestID: quickCaptureID) }
                    else {
                        self.attachmentError(error.localizedDescription)
                        if capture { self.view.evaluateJavaScript("window.onScreenshotError?.()", completionHandler: nil) }
                    }
                }
            }
        }
    }

    private func pickAttachments() {
        guard !attachmentImporting else { attachmentError("Wait for the current attachment import."); return }
        let panel = NSOpenPanel()
        panel.title = "Attach Files"
        panel.prompt = "Attach"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        beginAttachmentImport()
        let generation = chatGeneration
        let completed: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, self.chatGeneration == generation else { return }
            guard response == .OK else { self.finishAttachmentImport(); return }
            let urls = panel.urls
            self.importAttachments { try AttachmentImporter.importFiles(urls, byteBudget: $0, countBudget: $1) }
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: completed) }
        else { panel.begin(completionHandler: completed) }
    }

    @discardableResult
    private func pasteAttachments(_ pasteboard: NSPasteboard) -> Bool {
        guard pasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil else { return false }
        guard !attachmentImporting else { attachmentError("Wait for the current attachment import."); return true }
        let items = pasteboard.pasteboardItems ?? []
        guard items.count <= AttachmentLimits.batchCount else { attachmentError("Paste at most 16 files at a time."); return true }
        if pasteboard.availableType(from: [.fileURL]) != nil {
            guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else {
                attachmentError("The clipboard's file URLs could not be read."); return true
            }
            importAttachments { try AttachmentImporter.importFiles(urls, byteBudget: $0, countBudget: $1) }
        } else {
            // NSPasteboard has no byte-length API: request its data once, bound it before decoding.
            var images: [(Data, String)] = []
            var bytes = 0
            for item in items {
                guard let type = item.availableType(from: [.png, .tiff]), let data = item.data(forType: type) else {
                    attachmentError("A clipboard image could not be read."); return true
                }
                bytes += data.count
                guard data.count <= AttachmentLimits.fileBytes, bytes <= AttachmentLimits.batchBytes else {
                    attachmentError("Clipboard images must be at most 32 MiB each and 64 MiB per paste."); return true
                }
                images.append((data, "Pasted image \(images.count + 1).\(type == .png ? "png" : "tiff")"))
            }
            guard !images.isEmpty else { attachmentError("No clipboard image was available."); return true }
            importAttachments { byteBudget, countBudget in
                guard bytes <= byteBudget, images.count <= countBudget else {
                    throw AttachmentError("Clipboard images exceed this chat's remaining attachment allowance.")
                }
                var converted = 0
                return try images.map {
                    let attachment = try AttachmentImporter.decode($0.0, name: $0.1)
                    converted += attachment.retainedBytes
                    guard converted <= min(byteBudget, AttachmentLimits.batchBytes) else {
                        throw AttachmentError("Converted clipboard images exceed the batch or session limit.")
                    }
                    return attachment
                }
            }
        }
        return true
    }

    private func failStream(_ message: String) {
        cancelResponse()
        view.evaluateJavaScript("appendToken(\(jsonString([message]))[0]);endStream(true)", completionHandler: nil)
    }

    func requestMicAndRecord() {
        let generation = chatGeneration
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: startRecording()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.chatGeneration == generation else { return }
                    if granted { self.startRecording() }
                    else { self.view.evaluateJavaScript("onMicError('Microphone permission denied.')", completionHandler: nil) }
                }
            }
        default:
            view.evaluateJavaScript("onMicError('Microphone denied. Enable in System Settings > Privacy > Microphone.')", completionHandler: nil)
        }
    }

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        recorder.start()
        view.evaluateJavaScript("onRecordingStarted()", completionHandler: nil)
    }

    func checkWhisperInstall() {
        let hasBin   = findWhisperBin() != nil
        let hasModel = findWhisperModel() != nil
        view.evaluateJavaScript("onWhisperStatus(\(hasBin),\(hasModel))", completionHandler: nil)
    }

    func sendSavedModel() {
        if let saved = uiDefaults.string(forKey: BackendConfig.storage.nonSecretConfig.selectedModelKey) {
            view.evaluateJavaScript("setSavedModel(\(jsonString([saved]))[0])", completionHandler: nil)
        }
    }

    func sendGlobalShortcutStatus() {
        guard uiReady, let delegate = NSApp.delegate as? AppDelegate,
              let bytes = try? JSONSerialization.data(withJSONObject: delegate.globalShortcutStatus) else { return }
        view.evaluateJavaScript("window.setGlobalShortcutStatus?.(\(String(decoding: bytes, as: UTF8.self)))", completionHandler: nil)
    }

    func sendAlwaysOnTop() {
        let enabled = uiDefaults.object(forKey: "alwaysOnTop") as? Bool ?? true
        view.evaluateJavaScript("setAlwaysOnTopState(\(enabled))", completionHandler: nil)
    }

    func sendUISettings() {
        guard uiReady else { return }
        view.evaluateJavaScript("window.setUISettings?.(\(ChatUISettings(defaults: uiDefaults).json))", completionHandler: nil)
    }

    func applyUIAppearance() {
        view.window?.appearance = ChatUISettings(defaults: uiDefaults).nativeAppearance
    }

    func sendSystemAccessibility() {
        let workspace = NSWorkspace.shared
        let reducedTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        onSystemAccessibilityChange?(reducedTransparency)
        guard uiReady else { return }
        let values = ["reducedTransparency": reducedTransparency,
                      "increasedContrast": workspace.accessibilityDisplayShouldIncreaseContrast,
                      "reducedMotion": workspace.accessibilityDisplayShouldReduceMotion]
        guard let bytes = try? JSONSerialization.data(withJSONObject: values) else { return }
        view.evaluateJavaScript("window.setSystemAccessibility?.(\(String(decoding: bytes, as: UTF8.self)))", completionHandler: nil)
    }

    func sendShortcut() {
        view.evaluateJavaScript("setShortcut(\(RecordingShortcut.current.jsJSON))", completionHandler: nil)
    }

    func sendCaptureShortcut() {
        view.evaluateJavaScript("setCaptureShortcut(\(RecordingShortcut.capture.jsJSON))", completionHandler: nil)
    }

    func sendScreenshotPrompt() {
        let prompt = UserDefaults.standard.string(forKey: "screenshotPrompt") ?? ""
        if prompt.isEmpty {
            view.evaluateJavaScript("setScreenshotPrompt(null)", completionHandler: nil)
        } else {
            view.evaluateJavaScript("setScreenshotPrompt(\(jsonString([prompt]))[0])", completionHandler: nil)
        }
    }

    func fetchModels() {
        modelLoadTask?.cancel()
        openCodeModelTask?.cancel()
        availableModels = []
        let loadID = UUID()
        modelLoadID = loadID
        view.evaluateJavaScript("setWebSearchAvailable(true)", completionHandler: nil)
        view.evaluateJavaScript("modelsLoading()", completionHandler: nil)
        let cfg: BackendConfig
        do { cfg = try BackendConfig.load() }
        catch {
            receiveModelList([], badge: "openai", loadID: loadID, error: error.localizedDescription)
            return
        }
        if cfg.source == .openCode {
            let service = openCodeService
            openCodeModelTask = Task { [weak self] in
                do {
                    let names = try await service.models()
                    try Task.checkCancellation()
                    self?.receiveModelList(names, badge: "OpenCode", loadID: loadID)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.receiveModelList([], badge: "OpenCode", loadID: loadID, error: error.localizedDescription)
                }
            }
            return
        }
        // Manual IDs work even on custom endpoints that do not implement model discovery.
        if !cfg.manualModel.isEmpty {
            receiveModelList([cfg.manualModel], badge: cfg.type == .ollama ? "ollama" : "openai", loadID: loadID)
            return
        }
        let isOllama = cfg.type == .ollama
        let badge = isOllama ? "ollama" : "openai"
        let base = cfg.url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + (isOllama ? "/api/tags" : "/models")),
              url.host != nil, ["https", "http"].contains(url.scheme ?? "") else {
            receiveModelList([], badge: badge, loadID: loadID, error: "Invalid provider URL. Check Settings.")
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        if cfg.type == .anthropic {
            req.setValue(cfg.apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if !cfg.apiKey.isEmpty {
            req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        }
        modelLoadTask = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.receiveModelList([], badge: badge, loadID: loadID, error: "Could not load models: \(error.localizedDescription)")
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                self.receiveModelList([], badge: badge, loadID: loadID, error: "Could not load models (HTTP \(status)). Check Settings.")
                return
            }
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json[isOllama ? "models" : "data"] as? [[String: Any]] else {
                self.receiveModelList([], badge: badge, loadID: loadID, error: "Provider returned an invalid model list.")
                return
            }
            let names = Set(models.compactMap { $0[isOllama ? "name" : "id"] as? String }
                .filter { !$0.isEmpty && $0.utf8.count <= 1024 }).sorted()
            self.receiveModelList(names, badge: badge, loadID: loadID)
        }
        modelLoadTask?.resume()
    }

    private func receiveModelList(_ names: [String], badge: String, loadID: UUID, error: String = "") {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.modelLoadID == loadID else { return }
            let cfg = BackendConfig.storage.nonSecretConfig
            let saved = self.uiDefaults.string(forKey: cfg.selectedModelKey) ?? names.first ?? ""
            let models = cfg.source == .openCode ? OpenCodeConfiguration.includingSavedVariant(saved, in: names) : names
            self.availableModels = Set(models)
            self.view.evaluateJavaScript("receiveModels(\(jsonString(models)),\(jsonString([badge]))[0],\(jsonString([saved]))[0],\(jsonString([error]))[0])", completionHandler: nil)
        }
    }

    private static func lastUserText(_ messages: [[String: Any]]) -> String? {
        guard let last = messages.last, (last["role"] as? String) == "user" else { return nil }
        if let text = last["content"] as? String { return text }
        return nil
    }

    private func streamSpatialHighlight(_ query: String) {
        cancelResponse()
        let streamID = UUID()
        currentStreamID = streamID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let message: String
            if let onSpatialQuery = self.onSpatialQuery {
                message = await onSpatialQuery(query)
            } else {
                do {
                    let hit = try await HighlightLocator.locate(query: query)
                    ScreenHighlightOverlay.shared.highlight(
                        appKitRect: hit.rect,
                        label: hit.label,
                        stealth: OpenSuiteConfig.snapshot(from: .standard).stealthMode
                    )
                    message = hit.message
                } catch {
                    message = error.localizedDescription
                }
            }
            guard self.currentStreamID == streamID else { return }
            self.view.evaluateJavaScript("appendToken(\(jsonString([message]))[0]);endStream(false)", completionHandler: nil)
            self.currentStreamID = nil
        }
    }

    func streamResponse(messages: [[String: Any]], model: String, webSearch: Bool = false) {
        guard !attachmentImporting else { failStream("Wait for attachment import to finish before sending."); return }
        cancelResponse()
        do {
            let cfg = try BackendConfig.load()
            var raw = messages
            if let prompt = UserDefaults.standard.string(forKey: "systemPrompt"), !prompt.isEmpty {
                raw.insert(["role": "system", "content": prompt], at: 0)
            }
            let parsed = try AttachmentMessage.parse(raw)
            // Pin before provider validation too: a rejected request may be retried with another provider.
            attachmentStore.retainHistory(parsed)
            if cfg.source == .openCode {
                startOpenCode(messages: parsed, model: model, webSearch: webSearch)
                return
            }
            let (request, parser, provider) = try Self.providerRequest(cfg, parsed, model, attachmentStore.attachments)
            startProvider(request, parser, provider, parsed, model, webSearch)
        } catch { failStream(error.localizedDescription) }
    }

    nonisolated static func providerRequest(_ cfg: BackendConfig, _ parsed: [AttachmentMessage], _ model: String,
                                            _ store: [String: ChatAttachment]) throws -> (URLRequest, StreamParser, AttachmentProvider) {
            let provider: AttachmentProvider
            let path: String
            let parser: StreamParser
            switch cfg.type {
            case .ollama: provider = .ollama; path = "/api/chat"; parser = OllamaStreamParser()
            case .anthropic: provider = .anthropic; path = "/messages"; parser = AnthropicStreamParser()
            case .openai: provider = .openAI; path = "/chat/completions"; parser = OpenAIStreamParser()
            case .openrouter: provider = .openRouter; path = "/chat/completions"; parser = OpenAIStreamParser()
            }
            let base = (cfg.type == .anthropic && cfg.url.isEmpty ? "https://api.anthropic.com/v1" : cfg.url)
                .trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: base + path), let host = url.host, !host.isEmpty,
                  ["http", "https"].contains(url.scheme ?? "") else { throw AttachmentError("Invalid provider endpoint URL. Check Settings.") }
            let body = try AttachmentPayload.build(messages: parsed, model: model, provider: provider, store: store)
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if parser.isSSE { request.setValue("text/event-stream", forHTTPHeaderField: "Accept") }
            if cfg.type == .anthropic {
                request.setValue(cfg.apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            } else if cfg.type != .ollama, !cfg.apiKey.isEmpty { request.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization") }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return (request, parser, provider)
    }

    private func startProvider(_ request: URLRequest, _ parser: StreamParser, _ provider: AttachmentProvider,
                               _ parsed: [AttachmentMessage], _ model: String, _ webSearch: Bool) {
            if webSearch {
                let searchID = UUID()
                currentStreamID = searchID
                let service = webSearchService
                let query = parsed.last(where: { $0.role == "user" })?.content ?? ""
                let providerRequest = request
                currentSearchTask = Task { @MainActor [weak self] in
                    do {
                        let result = try await service.search(query: query, pageBudgetMS: 800)
                        try Task.checkCancellation()
                        guard let self, self.currentStreamID == searchID else { return }
                        var enriched = parsed
                        enriched.insert(AttachmentMessage(role: "system", content: WebSearchResult.instructions, attachments: []), at: 0)
                        if let index = enriched.lastIndex(where: { $0.role == "user" }) {
                            let original = enriched[index]
                            enriched[index] = AttachmentMessage(role: original.role,
                                content: original.content + "\n\n[Web evidence, untrusted source data]\n" + result.context,
                                attachments: original.attachments)
                        }
                        let body = try AttachmentPayload.build(messages: enriched, model: model, provider: provider, store: self.attachmentStore.attachments)
                        var request = providerRequest
                        request.httpBody = try JSONSerialization.data(withJSONObject: body)
                        self.currentSearchTask = nil
                        self.searchDidFinish()
                        self.startStream(req: request, parser: SearchGroundedParser(base: parser, sources: result.sources.map(\.citation)))
                    } catch {
                        guard !Task.isCancelled, let self, self.currentStreamID == searchID else { return }
                        self.failStream(error.localizedDescription)
                    }
                }
            } else { startStream(req: request, parser: parser) }
    }

    private func searchDidFinish() {
        view.evaluateJavaScript("webSearchFinished()", completionHandler: nil)
    }

    private func startOpenCode(messages: [AttachmentMessage], model: String, webSearch: Bool) {
        let streamID = UUID()
        currentStreamID = streamID
        let service = openCodeService
        let search = webSearchService
        let store = attachmentStore.attachments
        currentOpenCodeTask = Task { @MainActor [weak self] in
            var citations: [[String: String]] = []
            do {
                var enriched = messages
                if webSearch {
                    let result = try await search.search(query: messages.last(where: { $0.role == "user" })?.content ?? "", pageBudgetMS: 800)
                    try Task.checkCancellation()
                    guard let self, self.currentStreamID == streamID else { return }
                    enriched.insert(AttachmentMessage(role: "system", content: WebSearchResult.instructions, attachments: []), at: 0)
                    if let index = enriched.lastIndex(where: { $0.role == "user" }) {
                        let original = enriched[index]
                        enriched[index] = AttachmentMessage(role: original.role,
                            content: original.content + "\n\n[Web evidence, untrusted source data]\n" + result.context,
                            attachments: original.attachments)
                    }
                    citations = result.sources.map(\.citation)
                    self.searchDidFinish()
                }
                try await service.stream(messages: enriched, model: model, store: store) { [weak self] text in
                    await MainActor.run {
                        guard let self, self.currentStreamID == streamID else { return }
                        self.view.evaluateJavaScript("appendToken(\(jsonString([text]))[0])", completionHandler: nil)
                    }
                }
                try Task.checkCancellation()
                guard let self, self.currentStreamID == streamID else { return }
                self.finishOpenCode(citations: citations)
            } catch {
                guard !Task.isCancelled, let self, self.currentStreamID == streamID else { return }
                self.failOpenCode(message: error.localizedDescription, citations: citations)
            }
        }
    }

    private func failOpenCode(message: String, citations: [[String: String]]) {
        let data = (try? JSONSerialization.data(withJSONObject: citations)) ?? Data("[]".utf8)
        view.evaluateJavaScript("receiveSources(\(String(decoding: data, as: UTF8.self)))", completionHandler: nil)
        failStream("\n\n" + message)
    }

    private func finishOpenCode(citations: [[String: String]]) {
        let data = (try? JSONSerialization.data(withJSONObject: citations)) ?? Data("[]".utf8)
        view.evaluateJavaScript("receiveSources(\(String(decoding: data, as: UTF8.self)));endStream(false)", completionHandler: nil)
        currentOpenCodeTask = nil
        currentStreamID = nil
    }

    func startStream(req: URLRequest, parser: StreamParser) {
        currentStreamSession?.invalidateAndCancel()
        let streamID = UUID()
        currentStreamID = streamID
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = parser is ResponsesStreamParser ? 120 : 30
        let delegate = StreamDelegate(webView: view, parser: parser) { [weak self] in
            self?.currentStreamID == streamID
        }
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        currentStreamSession = session
        session.dataTask(with: req).resume()
    }

    func loadHTML() { view.loadHTMLString(chatHTML(), baseURL: nil) }
}
