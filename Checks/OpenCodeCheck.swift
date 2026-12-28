import Foundation

private final class MemoryPreferences: BackendPreferences {
    var values: [String: String] = [:]
    func string(forKey key: String) -> String? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? String }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

private final class MemoryCredentials: BackendCredentialStore {
    enum Failure: Error { case locked }
    var value: String? = "custom-fixture-key"
    var reads = 0, writes = 0
    var failRead = false
    func read() throws -> String? {
        reads += 1
        if failRead { throw Failure.locked }
        return value
    }
    func write(_ value: String) { writes += 1; self.value = value }
    func delete() { writes += 1; value = nil }
}

private actor Tokens {
    var text = ""
    func append(_ value: String) { text += value }
}

@main
struct OpenCodeCheck {
    static func require(_ value: Bool, _ message: String) {
        if !value { fatalError(message) }
    }

    static func fails(_ action: () throws -> Void) {
        do { try action(); fatalError("Expected failure") } catch {}
    }

    static func main() async throws {
        try settingsDraftChecks()
        let names = try OpenCodeConfiguration.parseModels(Data("github-copilot/auto\nnvidia/org/model\nutobo/gpt-6-astra\nutobo/gpt-6-astra\n".utf8))
        require(names == ["github-copilot/auto", "nvidia/org/model", "utobo/gpt-6-astra"], "Discovery must preserve arbitrary provider/model identities")
        let variant = try OpenCodeConfiguration.modelReference("nvidia/org/model#high")
        require(variant == ["providerID": "nvidia", "id": "org/model", "variant": "high"], "Model/variant parsing lost identity")
        require(OpenCodeConfiguration.includingSavedVariant("nvidia/org/model#high", in: names).contains("nvidia/org/model#high"), "Refreshing dropped a saved model variant")
        let exactModel = try OpenCodeConfiguration.selectedModel(override: "nvidia/org/model#high", picked: "github-copilot/auto")
        require(exactModel == "nvidia/org/model#high", "An entered variant did not override the base-model picker")
        require(try OpenCodeConfiguration.selectedModel(override: "", picked: "github-copilot/auto") == "github-copilot/auto", "Clearing the exact override did not restore picker selection")
        fails { _ = try OpenCodeConfiguration.selectedModel(override: "nvidia/org/model#", picked: "github-copilot/auto") }
        for bad in ["", "model", "/model", "provider/", "provider/model#", "p/m#a#b", "p#/m", "p/m\nx"] {
            fails { _ = try OpenCodeConfiguration.modelReference(bad) }
        }
        fails { _ = try OpenCodeConfiguration.parseModels(Data("No models found".utf8)) }
        let relativeOverrides = OpenCodeConfiguration.childEnvironment(
            ["OPENCODE_CONFIG": "configs/provider.json", "OPENCODE_CONFIG_DIR": "config-home"],
            relativeTo: URL(fileURLWithPath: "/fixture/caller"))
        require(relativeOverrides["OPENCODE_CONFIG"] == "/fixture/caller/configs/provider.json" &&
                relativeOverrides["OPENCODE_CONFIG_DIR"] == "/fixture/caller/config-home", "Override paths changed meaning when the child changed directory")

        let preferences = MemoryPreferences(), credentials = MemoryCredentials()
        let settings = BackendSettingsStore(preferences: preferences, credentials: credentials, openCodeAvailable: { true })
        BackendConfig.storage = settings // Never touch real preferences or Keychain.
        require(try settings.load().source == .openCode, "New installations should prefer available OpenCode")
        require(credentials.reads == 0, "OpenCode must not read a custom key")
        preferences.values["backendURL"] = "https://fixture.invalid/v1"
        require(try settings.load().source == .custom, "Existing custom settings must survive migration")
        var custom = BackendConfig(type: .anthropic, url: "https://fixture.invalid/v1", apiKey: "fixture-only", manualModel: "manual/private-model")
        try settings.save(custom)
        require(try settings.load().manualModel == "manual/private-model", "Manual model did not persist")
        preferences.values["openCodeSelectedModel"] = exactModel
        preferences.values["selectedModel"] = "manual/private-model"
        let writes = credentials.writes, reads = credentials.reads
        custom.source = .openCode
        try settings.save(custom)
        require(try settings.load().source == .openCode, "Provider mode did not persist")
        require(credentials.writes == writes && credentials.reads == reads && credentials.value == "fixture-only", "Switching modes mutated or read the custom credential")
        require(try settings.loadCustom().manualModel == "manual/private-model", "Switching to OpenCode discarded custom settings")
        require(preferences.values["openCodeSelectedModel"] == "nvidia/org/model#high" && preferences.values["selectedModel"] == "manual/private-model", "Switching providers overwrote persisted model identities")

        let image = ChatAttachment(id: UUID().uuidString, name: "capture.png", size: 3, kind: .image, bytes: Data([1,2,3]), text: nil, preview: nil)
        let pdf = ChatAttachment(id: UUID().uuidString, name: "paper.pdf", size: 3, kind: .pdf, bytes: Data([4,5,6]), text: nil, preview: nil)
        let text = ChatAttachment(id: UUID().uuidString, name: "notes.txt", size: 5, kind: .text, bytes: Data(), text: "notes", preview: nil)
        let messages = [AttachmentMessage(role: "system", content: "cite sources", attachments: []),
                        AttachmentMessage(role: "user", content: "prior question", attachments: [image.id]),
                        AttachmentMessage(role: "assistant", content: "prior answer", attachments: []),
                        AttachmentMessage(role: "user", content: "current question [1]", attachments: [pdf.id, text.id])]
        let store = [image.id: image, pdf.id: pdf, text.id: text]
        let payload = try OpenCodePayload.build(messages: messages, store: store)
        let prompt = payload["text"] as! String, files = payload["files"] as! [[String: Any]]
        require(prompt.contains("prior answer") && prompt.contains("cite sources") && prompt.contains("current question [1]") && prompt.contains("notes"), "History, system text, or text attachment was lost")
        require(prompt.contains("You are the assistant in Ghostbar, a chat application"), "Chat requests keep the Ghostbar assistant wrapper")
        let handsMessages = [
            AttachmentMessage(role: "system", content: "You control a Mac through structured GUI actions. Return only one JSON object for the next step.", attachments: []),
            AttachmentMessage(role: "user", content: "Goal:\nplay the best chess move\n\nAccessibility tree (normalized top-left x,y plus AX rects):\nAXButton \"Play\"", attachments: [image.id])
        ]
        let handsPayload = try OpenCodePayload.build(messages: handsMessages, store: [image.id: image], structured: true)
        let handsPrompt = handsPayload["text"] as! String
        require(!handsPrompt.contains("You are the assistant in Ghostbar, a chat application"),
                "Structured Hands requests skip the chat-assistant wrapper")
        require(!handsPrompt.contains("Reply directly with the answer"),
                "Structured Hands requests do not ask the model to reply in prose")
        require(handsPrompt.contains("structured GUI actions") && handsPrompt.contains("play the best chess move") && handsPrompt.contains("Accessibility tree"),
                "Structured Hands requests keep the JSON-action prompt and Accessibility tree")
        require((handsPayload["files"] as! [[String: Any]]).count == 1, "Structured Hands requests still attach the screenshot")
        let highlightMessages = [
            AttachmentMessage(role: "system", content: "Locate the on-screen control the user asked about. Return only JSON.", attachments: []),
            AttachmentMessage(role: "user", content: "User request:\nwhere is the button to open the grok bot\n\nAccessibility tree (index, role, title, AX frame x,y,width,height):\n[2] AXButton \"Open Grok Bot\" ax(200,40,80,24)", attachments: [image.id])
        ]
        let highlightPayload = try OpenCodePayload.build(messages: highlightMessages, store: [image.id: image], structured: true)
        let highlightPrompt = highlightPayload["text"] as! String
        require(!highlightPrompt.contains("You are the assistant in Ghostbar, a chat application") && highlightPrompt.contains("Return only JSON"),
                "Structured Highlight requests skip the chat-assistant wrapper")
        require(highlightPrompt.contains("where is the button to open the grok bot") && highlightPrompt.contains("ax(200,40,80,24)"),
                "Structured Highlight requests keep the raw query and AX bounding rects")
        require((highlightPayload["files"] as! [[String: Any]]).count == 1,
                "Structured Highlight requests attach the live PNG screenshot")
        require(files.count == 2 && (files[0]["uri"] as! String).hasPrefix("data:image/png;base64,") && (files[1]["uri"] as! String).hasPrefix("data:application/pdf;base64,"), "Images/PDFs must be native byte attachments")
        require((files[0]["name"] as! String).contains("Message 2"), "Historic image was not associated with its original message")
        fails { _ = try OpenCodePayload.build(messages: messages, store: [:]) }
        let bigPDF = ChatAttachment(id: pdf.id, name: pdf.name, size: 20_000_001, kind: .pdf, bytes: Data(count: 20_000_001), text: nil, preview: nil)
        fails { _ = try OpenCodePayload.build(messages: [messages[3]], store: [pdf.id: bigPDF, text.id: text]) }

        let parser = OpenCodeEventParser(sessionID: "ses_fixture")
        require(try parser.parse("data: {\"type\":\"session.text.delta\",\"data\":{\"sessionID\":\"ses_other\",\"delta\":\"wrong\"}}") == .ignored, "Cross-session event leak")
        require(try parser.parse("data: {\"type\":\"session.text.delta\",\"data\":{\"sessionID\":\"ses_fixture\",\"delta\":\"你好\"}}") == .token("你好"), "Unicode text lost")
        fails { _ = try parser.parse("data: not JSON") }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-opencode-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for mode in ["success", "error", "tool", "disconnect", "insecure", "cancel"] {
            let folder = root.appendingPathComponent(mode)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let executable = folder.appendingPathComponent("opencode")
            try Data(mockRuntime.utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let home = folder.appendingPathComponent("home"), configDirectory = folder.appendingPathComponent("config")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: false)
            try Data(#"{"models":["wrong/home-project-model"]}"#.utf8).write(to: home.appendingPathComponent("opencode.json"))
            let override = folder.appendingPathComponent("provider.json")
            try Data(#"{"models":["nvidia/org/model"],"key":"{env:GHOSTBAR_FIXTURE_API_KEY}"}"#.utf8).write(to: override)
            try Data(#"{"models":["github-copilot/auto"]}"#.utf8).write(to: configDirectory.appendingPathComponent("opencode.json"))
            // Entirely synthetic child environment: no real account credentials enter the mock.
            let environment = ["PATH": "/usr/bin:/bin", "HOME": home.path,
                "OPENCODE_CONFIG": override.path, "OPENCODE_CONFIG_DIR": configDirectory.path,
                "OPENCODE_CONFIG_CONTENT": #"{"models":["utobo/gpt-6-astra"],"key":"{env:GHOSTBAR_FIXTURE_API_KEY}"}"#,
                "OPENCODE_CLI_CONFIG_CONTENT": #"{"fixtureOverride":true}"#,
                "GHOSTBAR_FIXTURE_API_KEY": "fixture-substitution-value", "OPENCODE_API_KEY": "fixture-provider-value",
                "OPENCODE_DISABLE_PROJECT_CONFIG": "true", "OPENCODE_CONFIG_PROJECT_DISABLE": "true",
                "OPENCODE_SESSION_ID": "ses_inherited", "OPENCODE_CLIENT": "inherited-harness",
                "OPENCODE_SERVER_URL": "http://127.0.0.1:1", "OPENCODE_SERVER_PASSWORD": "inherited-password",
                "OPENCODE_SERVICE_URL": "http://127.0.0.1:1", "OPENCODE_PERMISSION": "inherited-permission",
                "OPENCODE_TERMINAL": "inherited-terminal"]
            let service = OpenCodeService(executable: executable, environment: environment)
            require(try await service.models() == names, "Mock CLI model discovery failed")
            let discovery = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("discovery.json"))) as! [String: String]
            require(!FileManager.default.fileExists(atPath: discovery["directory"]!), "Discovery working directory leaked")
            let tokens = Tokens()
            let task = Task {
                try await service.stream(messages: messages, model: "nvidia/org/model#high", store: store) { await tokens.append($0) }
            }
            if mode == "cancel" {
                for _ in 0..<100 {
                    if await tokens.text == "Hello " { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                task.cancel()
            }
            do {
                try await task.value
                require(mode == "success", "Expected stream failure for \(mode)")
                require(await tokens.text == "Hello 世界", "Chunked streaming lost text")
            } catch {
                require(mode != "success", "Mock stream failed: \(error)")
                require(!error.localizedDescription.contains("fixture-secret"), "Provider error leaked diagnostic secrets")
            }
            let record = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("record.json"))) as! [String: Any]
            require(record["deleted"] as? Bool == true, "Temporary session not cleaned up for \(mode)")
            require(record["interrupted"] as? Bool == true, "Temporary runtime not interrupted during cleanup")
            require(record["authorization"] as? Bool == true, "Local runtime did not use per-request authentication")
            require(!FileManager.default.fileExists(atPath: record["directory"] as! String), "Temporary working directory leaked")
            require(discovery["parent"] == record["parent"] as? String, "Discovery and inference used different project-config scopes")
            if mode == "insecure" { require(record["prompted"] as? Bool != true, "Prompt sent before checking deny-all permissions") }
        }
        if CommandLine.arguments.contains("--live-discovery") {
            let live = try await OpenCodeService().models()
            print("Live OpenCode discovery: \(live.count) models; no inference requested.")
        }
        print("OpenCode checks passed: provider-bound credential drafts, Keychain retry/replacement, exact variant selection, config/environment scope, preferences, attachments, protected runtime, SSE, errors, and cancellation.")
    }

    static func settingsDraftChecks() throws {
        let preferences = MemoryPreferences(), credentials = MemoryCredentials()
        let store = BackendSettingsStore(preferences: preferences, credentials: credentials)
        let original = BackendConfig(type: .openai, url: "https://first.invalid/v1", apiKey: "original-fixture-key")
        try store.save(original)
        let draft = BackendCredentialDraft(config: original)
        let writes = credentials.writes, reads = credentials.reads
        require(draft.changeProvider(type: .anthropic, url: "https://second.invalid/v1"), "Preset change did not invalidate credential binding")
        require(draft.hasChangedProvider, "Switching modes could restore the previous provider's stale model selection")
        let newProviderKey = try draft.resolveKey(entered: "") { try store.loadCustom().apiKey }
        require(newProviderKey.isEmpty && credentials.reads == reads, "New-provider requests silently reused the old stored API key")
        require(credentials.writes == writes && credentials.value == original.apiKey, "Changing a preset mutated the saved key before Save")
        require(!draft.changeProvider(type: .anthropic, url: " https://second.invalid/v1/ "), "Equivalent endpoint invalidated the newly entered key")
        require(try draft.resolveKey(entered: "second-provider-key", loadSaved: { throw MemoryCredentials.Failure.locked }) == "second-provider-key", "New-provider key entry was not usable")
        require(draft.changeProvider(type: .anthropic, url: "https://third.invalid/v1"), "Manual URL change did not invalidate credential binding")
        require(try draft.resolveKey(entered: "", loadSaved: { throw MemoryCredentials.Failure.locked }).isEmpty, "URL change attempted to reload another endpoint's credential")

        var fromOpenCode = original
        fromOpenCode.source = .openCode
        fromOpenCode.apiKey = ""
        let retryDraft = BackendCredentialDraft(config: fromOpenCode)
        credentials.failRead = true
        fails { _ = try retryDraft.resolveKey(entered: "") { try store.loadCustom().apiKey } }
        let failedReads = credentials.reads
        credentials.failRead = false
        var replacement = original
        replacement.apiKey = try retryDraft.resolveKey(entered: "explicit-replacement") { try store.loadCustom().apiKey }
        require(replacement.apiKey == "explicit-replacement" && credentials.reads == failedReads, "Retry overwrote the explicit replacement with a newly readable stored key")
        require(credentials.value == original.apiKey && credentials.writes == writes, "Entering a replacement saved before Save")
        try store.save(replacement)
        require(credentials.value == "explicit-replacement", "Save did not retain the explicit replacement")

        let unresolved = BackendCredentialDraft(config: fromOpenCode)
        credentials.failRead = true
        let beforeFailedSave = credentials.writes
        for _ in 0..<2 {
            fails {
                var config = original
                config.apiKey = try unresolved.resolveKey(entered: "") { try store.loadCustom().apiKey }
                try store.save(config)
            }
        }
        require(credentials.value == "explicit-replacement" && credentials.writes == beforeFailedSave,
                "A failed Keychain read with no replacement silently deleted the stored key")
        credentials.failRead = false
        require(try unresolved.resolveKey(entered: "") { try store.loadCustom().apiKey } == "explicit-replacement",
                "An empty unresolved field did not retry loading the saved key")
    }

    // A local mock executable/server exercises the same process + HTTP route as production.
    // It never contacts a provider, reads credentials, or uses the user's OpenCode configuration.
    static let mockRuntime = #"""
    #!/usr/bin/python3
    import sys, os, json, threading, time, base64
    from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
    from pathlib import Path
    root = Path(__file__).parent
    mode = root.name
    assert os.environ['OPENCODE_API_KEY'] == 'fixture-provider-value'
    assert json.loads(os.environ['OPENCODE_CLI_CONFIG_CONTENT']) == {'fixtureOverride': True}
    assert os.environ['OPENCODE_DISABLE_PROJECT_CONFIG'] == 'true'
    assert os.environ['OPENCODE_CONFIG_PROJECT_DISABLE'] == 'true'
    assert os.environ.get('OPENCODE_SERVER_PASSWORD') != 'inherited-password'
    for key in ['OPENCODE_SESSION_ID', 'OPENCODE_CLIENT', 'OPENCODE_SERVER_URL', 'OPENCODE_SERVICE_URL', 'OPENCODE_PERMISSION', 'OPENCODE_TERMINAL']:
        assert key not in os.environ
    assert Path.cwd() != Path(os.environ['HOME']).resolve()
    assert (os.stat(os.getcwd()).st_mode & 0o777) == 0o700
    configs = [json.loads(Path(os.environ['OPENCODE_CONFIG']).read_text()),
               json.loads((Path(os.environ['OPENCODE_CONFIG_DIR']) / 'opencode.json').read_text()),
               json.loads(os.environ['OPENCODE_CONFIG_CONTENT'])]
    for config in (configs[0], configs[2]):
        key = config['key'].removeprefix('{env:').removesuffix('}')
        assert os.environ[key] == 'fixture-substitution-value'
    project = Path.cwd() / 'opencode.json'
    if project.exists(): configs.append(json.loads(project.read_text()))
    models = sorted({name for config in configs for name in config['models']})
    assert models == ['github-copilot/auto', 'nvidia/org/model', 'utobo/gpt-6-astra']
    if sys.argv[1] == 'models':
        assert sys.argv[1:] == ['models', '--standalone']
        assert 'OPENCODE_SERVER_PASSWORD' not in os.environ
        (root / 'discovery.json').write_text(json.dumps({'directory':os.getcwd(), 'parent':str(Path.cwd().parent)}))
        print('\n'.join(models))
        sys.exit(0)
    assert sys.argv[1:] == ['serve', '--hostname', '127.0.0.1', '--port', '0']
    state = {'directory': os.getcwd(), 'parent': str(Path.cwd().parent)}
    gate = threading.Event()
    def save():
        (root / 'record.json').write_text(json.dumps(state))
    class Handler(BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'
        def log_message(self, *args): pass
        def auth(self):
            wanted = 'Basic ' + base64.b64encode(('opencode:' + os.environ['OPENCODE_SERVER_PASSWORD']).encode()).decode()
            assert self.headers['Authorization'] == wanted
            state['authorization'] = True
        def body(self): return json.loads(self.rfile.read(int(self.headers.get('Content-Length', '0'))) or b'{}')
        def result(self, obj):
            raw = json.dumps(obj).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        def event(self, kind, **data):
            raw = ('data: ' + json.dumps({'type':kind,'data':{'sessionID':'ses_fixture',**data}}, ensure_ascii=False) + '\n\n').encode()
            for start in range(0, len(raw), 7):
                self.wfile.write(raw[start:start+7]); self.wfile.flush()
        def do_GET(self):
            self.auth()
            if self.path == '/openapi.json':
                self.result({'components':{'schemas':{'Permission.Ruleset':{},'PromptInput.FileAttachment':{}}}}); return
            assert self.path == '/api/event'
            self.send_response(200)
            self.send_header('Content-Type','text/event-stream')
            self.send_header('Connection','close')
            self.end_headers()
            self.event('server.connected')
            gate.wait(5)
            if mode == 'error': self.event('session.execution.failed', error={'message':'fixture-secret'}); return
            if mode == 'tool': self.event('session.tool.input.started'); return
            self.event('session.text.delta', delta='Hello ')
            if mode == 'cancel':
                gate.clear(); gate.wait(10); return
            if mode == 'disconnect': return
            self.event('session.text.delta', delta='世界')
            self.event('session.execution.succeeded')
        def do_POST(self):
            self.auth(); body = self.body()
            if self.path == '/api/session':
                assert body['permissions'] == [{'action':'*','resource':'*','effect':'deny'}]
                assert body['model'] == {'providerID':'nvidia','id':'org/model','variant':'high'}
                assert body['model']['providerID'] + '/' + body['model']['id'] in models
                assert os.path.realpath(body['location']['directory']) == os.getcwd()
                permissions = [] if mode == 'insecure' else body['permissions']
                self.result({'data':{'id':'ses_fixture','permissions':permissions}})
            elif self.path.endswith('/interrupt'):
                state['interrupted'] = True; gate.set(); self.result({})
            elif self.path.endswith('/prompt'):
                assert len(body['files']) == 2 and 'prior answer' in body['text'] and 'notes' in body['text']
                state['prompted'] = True; self.result({}); gate.set()
            else: raise AssertionError(self.path)
            save()
        def do_DELETE(self):
            self.auth(); assert self.path == '/api/session/ses_fixture'
            state['deleted'] = True; save(); self.result({})
    server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    print('server listening on http://127.0.0.1:' + str(server.server_port), flush=True)
    server.serve_forever()
    """#
}
