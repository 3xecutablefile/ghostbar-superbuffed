// Swift 5.9; WebSearchCheck.swift; macOS parser and actual WKWebView regression check.
import Foundation
import WebKit
import AppKit

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
}

func event(_ value: [String: Any]) -> String {
    String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
}

@MainActor
final class Page: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var ready: CheckedContinuation<Void, Error>?
    var sent: [[String: Any]] = []
    var opened: [String] = []
    var captureSettingsOpened = false
    var pinChanges: [Bool] = []
    var savedModels: [String] = []
    var copied: [String] = []
    var removed: [String] = []
    var pickerOpened = false
    var clearCalls = 0
    var uiSettingsSaved: [[String: Any]] = []
    var previews: [String] = []
    var quickCaptures: [String] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "sendMessage", let body = message.body as? [String: Any] { sent.append(body) }
        if message.name == "openSource", let url = message.body as? String { opened.append(url) }
        if message.name == "openCaptureSettings" { captureSettingsOpened = true }
        if message.name == "setAlwaysOnTop", let enabled = message.body as? Bool { pinChanges.append(enabled) }
        if message.name == "saveModel", let model = message.body as? String { savedModels.append(model) }
        if message.name == "copyText", let text = message.body as? String { copied.append(text) }
        if message.name == "removeAttachment", let id = message.body as? String { removed.append(id) }
        if message.name == "pickAttachments" { pickerOpened = true }
        if message.name == "clearChat" { clearCalls += 1 }
        if message.name == "saveUISettings", let settings = message.body as? [String: Any] { uiSettingsSaved.append(settings) }
        if message.name == "previewAttachment", let id = message.body as? String { previews.append(id) }
        if message.name == "quickCapture", let body = message.body as? [String: Any], let id = body["requestID"] as? String { quickCaptures.append(id) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready?.resume(); ready = nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        ready?.resume(throwing: error); ready = nil
    }
}

@main
struct WebSearchCheck {
    @MainActor static func main() async {
        do { try await run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor static func run() async throws {
        let citation: [String: Any] = ["type": "url_citation", "url": "https://example.com/source", "title": "Café & evidence"]
        let answer = "Café — verified."
        let completion: [String: Any] = ["type": "response.completed", "response": ["output": [
            ["type": "reasoning"],
            ["type": "message", "content": [["type": "output_text", "text": answer, "annotations": [citation]]]]
        ]]]
        let events = [
            event(["type": "response.output_text.delta", "delta": answer]),
            event(["type": "response.output_text.done", "text": answer]),
            event(["type": "response.output_text.annotation.added", "annotation": citation]),
            event(["type": "response.output_text.annotation.added", "annotation": ["type": "url_citation", "url": "javascript:alert(1)"]]),
            event(completion), event(completion)
        ]
        let wire = events.map { "event: ignored\r\ndata: \($0)\r\n\r\n" }.joined()
        let parser = ResponsesStreamParser()
        var decoder = StreamDecoder(isSSE: true), text = ""
        for byte in wire.utf8 {
            for record in decoder.feed(Data([byte])) { text += parser.token(from: record) ?? "" }
        }
        for record in decoder.finish() { text += parser.token(from: record) ?? "" }
        require(text == answer, "Unicode fragmentation or duplicate text")
        require(parser.sources.count == 1, "Citation deduplication / URL validation")
        require(parser.errorMessage == nil, "Completed response marked failed")
        require(parser.isComplete, "Completed response not terminal")
        let fallback = ResponsesStreamParser()
        require(fallback.token(from: event(completion)) == answer, "Final output fallback")
        let failed = ResponsesStreamParser()
        _ = failed.token(from: event(["type": "error", "error": ["message": "Search disabled"]]))
        require(failed.errorMessage == "Search disabled", "Midstream error lost")
        require(failed.isComplete, "Error not terminal")
        let incomplete = ResponsesStreamParser()
        _ = incomplete.token(from: event(["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]]))
        require(incomplete.errorMessage == "max_output_tokens", "Incomplete reason lost")
        require(ResponsesStreamParser().errorMessage != nil, "Truncated stream accepted")
        var multiline = StreamDecoder(isSSE: true)
        let records = multiline.feed(Data("data: {\ndata: \"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\n".utf8))
        require(records.count == 1 && OpenAIStreamParser().token(from: records[0]) == "OK", "Multiline SSE / Chat Completions")
        var ollama = StreamDecoder(isSSE: false)
        _ = ollama.feed(Data("{\"message\":{\"content\":\"OK\"}}".utf8))
        require(OllamaStreamParser().token(from: ollama.finish()[0]) == "OK", "Unterminated Ollama record")
        let chatError = OpenAIStreamParser(), anthropicError = AnthropicStreamParser(), ollamaError = OllamaStreamParser()
        _ = chatError.token(from: event(["error": ["message": "Fixture quota exceeded"]]))
        _ = anthropicError.token(from: event(["type": "error", "error": ["message": "Fixture overloaded"]]))
        _ = ollamaError.token(from: event(["error": "Fixture model unavailable"]))
        require(chatError.isComplete && chatError.errorMessage == "Fixture quota exceeded", "OpenAI streaming error lost")
        require(anthropicError.isComplete && anthropicError.errorMessage == "Fixture overloaded", "Anthropic streaming error lost")
        require(ollamaError.isComplete && ollamaError.errorMessage == "Fixture model unavailable", "Ollama streaming error lost")

        _ = NSApplication.shared
        let picker = PrivateDropdown()
        picker.selected = "model:13b"
        picker.items = ["model:7b", "model:13b", "other"]
        picker.filter("MODEL 13B")
        require(picker.filteredItems == ["model:13b"], "Native model search")
        picker.filter("no-such-model")
        require(picker.filteredItems.isEmpty && picker.selected == "model:13b", "Filtering overwrote native selection")
        picker.items = []
        require(picker.numberOfRows(in: NSTableView()) == 0, "Placeholder became a selectable model")
        let page = Page(), config = WKWebViewConfiguration()
        for name in ["sendMessage", "loadModels", "checkWhisper", "initModel", "openSource", "stopStream",
                     "closeWindow", "openSettings", "startRecording", "stopRecording", "captureScreen", "quickCapture", "clearScreenshot", "openCaptureSettings", "setAlwaysOnTop", "saveModel", "pickAttachments", "removeAttachment", "copyText", "clearChat", "saveUISettings", "previewAttachment", "dragWindow"] {
            config.userContentController.add(page, name: name)
        }
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        view.navigationDelegate = page
        try await withCheckedThrowingContinuation { continuation in
            page.ready = continuation
            view.loadHTMLString(chatHTML(), baseURL: nil)
        }
        let result = try await view.evaluateJavaScript(#"""
        (() => {
          function check(ok, message) { if (!ok) throw new Error(message); }
          setGlobalShortcutStatus({shortcut:'⌘K', mode:'Native', detail:'Registered'});
          check(document.getElementById('global-shortcut-status').textContent === '⌘K · Native', 'Actual global shortcut is visible');
          setGlobalShortcutStatus({shortcut:'⌃⌥⌘G', mode:'Event tap', detail:'Enabled'});
          check(document.getElementById('global-shortcut-status').textContent === '⌃⌥⌘G · Event tap', 'Global backend status updates');
          setGlobalShortcutStatus(null);
          const modifiers = {key:'Alt', metaKey:true, altKey:true, bubbles:true};
          document.dispatchEvent(new KeyboardEvent('keydown', modifiers));
          check(_scArmed, 'Modifier-only microphone chord did not arm');
          resetShortcutArming(); // Native hide/show after the tap consumed Command+Option+M.
          document.dispatchEvent(new KeyboardEvent('keyup', {key:'Alt', bubbles:true}));
          check(!_scArmed && !_scCapArmed && micState === 'idle', 'Consumed global chord triggered microphone');
          document.dispatchEvent(new KeyboardEvent('keydown', modifiers));
          window.dispatchEvent(new Event('blur'));
          check(!_scArmed && !_scCapArmed, 'Focus loss retained an armed shortcut');
          setSavedModel('model:13b');
          receiveModels(['model:7b', 'model:13b', ...Array.from({length:450}, (_,i) => 'other-' + i)], 'ollama', 'model:13b');
          check(model === 'model:13b' && modelName.textContent === 'model:13b', 'Exact saved model variant');
          modelBtn.click();
          modelSearch.click();
          check(modelDropdown.classList.contains('open'), 'Clicking search closed picker');
          modelSearch.value = 'MoDeL 13b';
          modelSearch.dispatchEvent(new Event('input', {bubbles:true}));
          check(modelResults.children.length === 1 && modelResults.firstChild.textContent === 'model:13b', 'Model filter');
          modelSearch.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
          check(window.savedModel === 'model:13b' && !modelDropdown.classList.contains('open'), 'Selection not saved/closed');
          receiveModels([], 'ollama', 'model:13b', 'Temporary network error');
          check(model === 'model:13b' && modelResults.children.length === 0, 'Network failure lost saved selection');
          modelSearch.value = '';
          receiveModels(['mock-A', 'mock-B'], 'openai', 'model:13b');
          check(model === 'model:13b' && modelStatus.textContent.includes('unavailable'), 'Missing saved model silently replaced');
          modelBtn.click(); modelSearch.value = 'mock';
          modelSearch.dispatchEvent(new Event('input', {bubbles:true}));
          modelSearch.dispatchEvent(new KeyboardEvent('keydown', {key:'ArrowDown', bubbles:true}));
          modelSearch.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
          check(model === 'mock-B', 'Arrow selection');
          modelBtn.click(); modelSearch.value = 'no-such-model';
          modelSearch.dispatchEvent(new Event('input', {bubbles:true}));
          check(modelResults.children.length === 0 && modelStatus.textContent === 'No matching models', 'Empty search state');
          modelSearch.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true}));
          check(modelBtn.getAttribute('aria-expanded') === 'false' && model === 'mock-B', 'Escape changed selection');
          receiveModels(['late:1', 'late:2'], 'ollama', '');
          setSavedModel('late:2');
          check(model === 'late:2' && modelName.textContent === 'late:2', 'Late saved-model callback');
          receiveModels(['gpt-6-astra'], 'openai', 'gpt-6-astra');
          setAlwaysOnTopState(false);
          const pin = document.getElementById('pin-btn');
          check(pin.title === 'Keep on top: off' && pin.getAttribute('aria-pressed') === 'false', 'Saved pin state');
          pin.click();
          check(pin.title === 'Keep on top: on' && pin.getAttribute('aria-pressed') === 'true', 'Pin enabled state');
          pin.click();
          check(pin.title === 'Keep on top: off', 'Pin disabled state');
          check(webBtn.disabled, 'Search must start unavailable');
          setWebSearchAvailable(true);
          receiveModels(['gpt-6-astra'], 'openai');
          webBtn.click();
          check(webBtn.getAttribute('aria-pressed') === 'true', 'Toggle state');
          sendText('Find café documentation');
          check(webBtn.disabled && busy, 'Search locked during request');
          appendToken('See');
          check(currentBody.textContent.includes('See') && streamRenderTimer === null, 'First token rendered immediately');
          appendToken(' [the source](https://example.com/source?a=1&b=2).');
          receiveSources([
            {url:'https://example.com/source', title:'<img src=x onerror=alert(1)>'},
            {url:'javascript:alert(1)', title:'Bad'}
          ]);
          endStream(false);
          check(document.querySelectorAll('.sources a').length === 1, 'Source URL filtering');
          check(!document.querySelector('.sources img'), 'Source title escaping');
          check(document.querySelector('.body.rendered a').href === 'https://example.com/source?a=1&b=2', 'Markdown link');
          document.querySelector('.sources a').click();
          sendText('A request that fails');
          appendToken('Search unavailable');
          endStream(true);
          check(!messages.some(m => m.role === 'assistant' && m.content === 'Search unavailable'), 'Error polluted history');
          webBtn.click();
          sendText('A later ordinary request');
          document.querySelector('.retry-btn').click();
          check(lastUserText === 'A later ordinary request', 'Retry modified active request');
          appendToken('Later answer');
          endStream(false);
          document.querySelector('.retry-btn').click();
          check(lastWebSearch === true && lastUserText === 'A request that fails', 'Retry lost original request');
          document.getElementById('btn').click();
          check(!busy && !webBtn.disabled, 'Stop did not reset controls');
          setWebSearchAvailable(false);
          check(webBtn.disabled && !webSearch, 'Unsupported backend');
          screenshotBtn.disabled = true;
          onScreenshotError(true);
          check(!pendingAttachments.length && !screenshotBtn.disabled, 'Denied capture falsely attached');
          check(document.getElementById('capture-permission').style.display === 'block', 'Missing permission guidance');
          document.getElementById('capture-settings-btn').click();
          receiveAttachments([{id:'preview-only', name:'Screenshot.png', size:1024, kind:'image'}]);
          check(document.getElementById('capture-permission').style.display === 'none', 'Successful capture retained permission error');
          document.querySelector('#attachments button[aria-label^="Remove "]').click();
          return 'PASS';
        })()
        """#)
        require(result as? String == "PASS", "WKWebView script failed")
        // Allow native script messages posted by the last JS evaluation to arrive.
        try await Task.sleep(nanoseconds: 150_000_000)
        require(page.sent.compactMap { $0["webSearch"] as? Bool } == [true, true, false, true], "Native webSearch bridge")
        require(page.opened == ["https://example.com/source"], "Source link bridge")
        require(page.captureSettingsOpened, "Screen Recording Settings bridge")
        require(page.pinChanges == [true, false], "Pin state bridge")
        require(page.savedModels == ["model:13b", "mock-B"], "Model persistence bridge")
        _ = try await view.evaluateJavaScript("setWebSearchAvailable(true);sendText('Native stream test', false, true)")
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://example.com")!)
        let delegate = StreamDelegate(webView: view, parser: ResponsesStreamParser(), isCurrent: { true })
        delegate.urlSession(session, dataTask: task, didReceive: Data(wire.utf8))
        // A terminal SSE event must finish before EOF; late cancellation is ignored.
        delegate.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        try await Task.sleep(nanoseconds: 150_000_000)
        let terminalOK = try await view.evaluateJavaScript("!busy && document.querySelectorAll('.retry-btn').length === 0 && messages[messages.length - 1].content === 'Café — verified.'")
        require(terminalOK as? Bool == true, "Native terminal event/late cancellation handling")
        let rich = try await view.evaluateJavaScript(#"""
        (() => {
          function check(ok, message) { if (!ok) throw new Error(message); }
          const probe = document.createElement('div'); probe.className = 'body rendered';
          const math = String.raw`Question 5

          Subtract the indices:
          \[
          n^4 \div n^{\frac12}=n^{4-\frac12}=\boxed{n^{\frac72}}
          \]

          Question 6

          \[7^2 \times 7^3=7^{2+3}=\boxed{7^5}\]`;
          probe.innerHTML = renderMarkdown(math.replace(/^          /gm, ''));
          check(probe.querySelectorAll('.katex').length === 2, 'Requested equations render');
          check(probe.querySelectorAll('math').length === 2, 'Accessible math markup');
          for (const equation of [String.raw`\sqrt{12}=2\sqrt{3}`, String.raw`\sqrt[3]{\frac{x+1}{x-1}}`,
            String.raw`\overrightarrow{AB}\quad\widehat{ABC}\quad\underbrace{x+y}_{n}\quad\cancel{x}`,
            String.raw`\left(\begin{matrix}1&2\\3&4\end{matrix}\right)\quad\sum_{n=1}^{\infty}\frac1{n^2}`]) {
            const expected = document.createElement('div');
            expected.innerHTML = katex.renderToString(equation, {displayMode:true, trust:false});
            probe.innerHTML = renderMarkdown('\\[' + equation + '\\]');
            const original = Array.from(expected.querySelectorAll('svg,svg *,math,math *'));
            const rendered = Array.from(probe.querySelectorAll('svg,svg *,math,math *'));
            check(original.length === rendered.length, 'Math geometry removed: ' + equation);
            original.forEach((node, index) => {
              for (const attr of node.attributes) {
                check(rendered[index].getAttribute(attr.name) === attr.value,
                  'Math attribute lost: ' + node.localName + '.' + attr.name + ' in ' + equation);
              }
            });
          }
          probe.innerHTML = renderMarkdown(String.raw`Inline \(x^2\), $y^2$ and $$z^2$$. Prices $5 and $10. ` + 'Code `$literal$`');
          check(probe.querySelectorAll('.katex').length === 3, 'Math delimiters / currency: ' + probe.textContent);
          check(probe.querySelector('code').textContent === '$literal$', 'Math changed inline code');
          const code = 'const value = "<img src=x onerror=alert(1)>";\nconsole.log(value);';
          probe.innerHTML = renderMarkdown('```js\n' + code + '\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n- [x] Done');
          check(probe.querySelector('pre').dataset.language === 'javascript', 'Language label');
          check(probe.querySelector('.hljs-keyword') && probe.querySelector('code').textContent === code, 'Highlight / exact code');
          check(probe.querySelector('table') && probe.querySelector('input:checked'), 'GFM table / task list');
          addCodeCopyButtons(probe); probe.querySelector('.code-copy-btn').click(); onCopyResult(true);
          check(probe.querySelector('.code-copy-btn').textContent === 'Copied', 'Code copy feedback');
          probe.innerHTML = renderMarkdown('<script>alert(1)</script>\n\n![remote](https://example.com/leak.png) [bad](javascript:alert(1))');
          check(!probe.querySelector('script,img,iframe,[onerror],a[href^="javascript:"]'), 'Untrusted output / remote image');
          check(!document.querySelector('script[src],link[href^="http"]'), 'Renderer assets must be offline');
          probe.innerHTML = renderMarkdown(String.raw`\[\notARealCommand{\]`);
          check(probe.textContent.includes('notARealCommand'), 'Malformed math fallback');

          const a = {id:'11111111-1111-4111-8111-111111111111', name:'Screenshot.png', size:1234, kind:'image'};
          const b = {id:'22222222-2222-4222-8222-222222222222', name:'source.swift', size:222, kind:'text'};
          const c = {id:'33333333-3333-4333-8333-333333333333', name:'new draft.pdf', size:333, kind:'pdf'};
          document.getElementById('attach-btn').click();
          setAttachmentImporting(true);
          document.getElementById('inp').value = 'Keep this draft'; send();
          check(!busy && document.getElementById('inp').value === 'Keep this draft', 'Import must block send without losing draft');
          receiveAttachments([a,b]); setAttachmentImporting(false);
          check(document.querySelectorAll('#attachments .attachment').length === 2, 'Attachment previews');
          sendText('Review attached files');
          appendToken('```python\nprint("hello")\n```\n\n' + String.raw`\[x^2\]`);
          flushStreamRender();
          check(currentBody.querySelector('.katex') && currentBody.querySelector('pre code'), 'Streaming rich rendering');
          const raw = currentBody.dataset.raw;
          endStream(false);
          check(messages.at(-1).content === raw && !messages.at(-1).content.includes('Copy code'), 'Raw history preserved');
          sendText('Follow up'); appendToken('Failed'); endStream(true);
          receiveAttachments([c]);
          document.querySelector('.retry-btn').click();
          check(pendingAttachments.length === 1 && pendingAttachments[0] === c.id, 'Retry consumed new draft attachments');
          appendToken('Partial ' + String.raw`\(y^2\)`); flushStreamRender();
          document.getElementById('btn').click();
          check(messages.at(-1).content === 'Partial ' + String.raw`\(y^2\)`, 'Stop lost raw math');
          check(messages.some(m => m.attachments?.includes(a.id)), 'Follow-up / retry lost original attachment IDs');
          document.querySelector('#attachments button').click();
          check(!pendingAttachments.length, 'Attachment removal');
          receiveAttachments([c]); document.getElementById('inp').value = '';
          webSearch = true; updateWebButton(); send();
          check(!busy && pendingAttachments.includes(c.id) && document.getElementById('attachment-error').textContent.includes('Type a search question'), 'Attachment-only search used a fabricated query');
          webSearch = false; updateWebButton(); send();
          check(lastAttachments[0] === c.id && lastUserText.includes('attached files'), 'Attachment-only send');
          appendToken('Done'); endStream(false);
          return 'PASS';
        })()
        """#)
        require(rich as? String == "PASS", "Rich content and attachments")
        try await Task.sleep(nanoseconds: 150_000_000)
        require(page.copied == ["const value = \"<img src=x onerror=alert(1)>\";\nconsole.log(value);"], "Native code copy bridge")
        require(page.pickerOpened && page.removed.contains("33333333-3333-4333-8333-333333333333"), "Native picker / removal bridge")
        let followup = page.sent.first { ($0["messages"] as? [[String: Any]])?.last?["content"] as? String == "Follow up" }
        require((followup?["messages"] as? [[String: Any]])?.contains { ($0["attachments"] as? [String])?.count == 2 } == true,
                "Native follow-up payload lost earlier files")
        let cleared = try await view.evaluateJavaScript(#"""
        (() => {
          function check(ok, message) { if (!ok) throw new Error(message); }
          const selected = model, search = webSearch, pin = alwaysOnTop;
          receiveAttachments([{id:'44444444-4444-4444-8444-444444444444',name:'draft.txt',kind:'text',size:10}]);
          sendText('Discard this conversation'); appendToken('Partial response');
          document.getElementById('inp').value = 'Unsent draft';
          setAttachmentImporting(true);
          document.getElementById('clear-chat-btn').click();
          check(uiDialog.open, 'New chat must confirm loss of conversation');
          document.getElementById('dialog-confirm').click();
          check(!busy && !streaming && !currentBody && !streamRenderTimer && !attachmentImporting, 'Clear did not reset active state');
          check(!messages.length && !pendingAttachments.length && !attachmentMetadata.size && !lastAttachments.length && !lastUserText,
            'Clear retained conversation or attachments');
          check(!document.querySelector('#msgs .msg') && !document.getElementById('inp').value && !document.getElementById('btn').disabled,
            'Clear left content or disabled input');
          check(model === selected && webSearch === search && alwaysOnTop === pin, 'Clear changed preferences');
          appendToken('Late token'); endStream(true);
          check(!document.querySelector('#msgs .msg') && !messages.length, 'Late response restored cleared chat');
          sendText('Fresh conversation');
          check(messages.length === 1 && messages[0].content === 'Fresh conversation' && !messages[0].attachments.length, 'Next request retained old context');
          appendToken('Fresh answer'); endStream(false);
          return 'PASS';
        })()
        """#)
        require(cleared as? String == "PASS", "Clear chat behavior")
        try await Task.sleep(nanoseconds: 150_000_000)
        require(page.clearCalls == 1, "Clear chat native bridge")
        let ux = try await view.evaluateJavaScript(#"""
        (() => {
          function check(ok, message) { if (!ok) throw new Error(message); }
          document.getElementById('clear-chat-btn').click();
          check(uiDialog.open, 'Clear confirmation missing'); document.getElementById('dialog-cancel').click();
          check(messages.length === 2, 'Cancel discarded chat');
          clearChat();
          check(document.querySelector('#empty-state h1') && document.getElementById('app').classList.contains('is-empty'), 'New empty state');
          check(!document.querySelector('.starter-grid,.hero-icon,#composer-footnote'), 'Decorative chrome returned');
          check(document.getElementById('composer').getBoundingClientRect().height < 110, 'Empty composer is oversized');
          check(document.getElementById('header').getBoundingClientRect().height <= 52, 'Header is oversized');
          check(document.getElementById('screenshot-btn').closest('#composer'), 'Capture must be in the composer');
          check(document.getElementById('quick-capture-btn').closest('#composer'), 'Quickcapture must be in the composer');
          document.getElementById('view-options-btn').click();
          check(!viewMenu.hidden, 'View menu missing');
          saveUISetting('appearance', 'dark'); saveUISetting('textScale', 1.25); saveUISetting('sendWithCommand', true);
          check(document.documentElement.dataset.appearance === 'dark' && document.getElementById('text-scale-value').textContent === '125%', 'Appearance / scale not applied');
          closeViewMenu();
          receiveAttachments([{id:'55555555-5555-4555-8555-555555555555',name:'original.txt',kind:'text',size:50}]);
          input.value = 'Original question';
          input.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
          check(!busy, 'Command-send preference ignored');
          input.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', metaKey:true, bubbles:true}));
          check(busy, 'Command Return did not send');
          appendToken('Original reply\n\n```js\nconst value = 1;\n```'); endStream(false);
          input.value = 'Preserve my draft';
          receiveAttachments([{id:'66666666-6666-4666-8666-666666666666',name:'draft.txt',kind:'text',size:50}]);
          document.querySelector('.edit-btn').click();
          check(editingMessage && input.value === 'Original question', 'Edit did not load original text');
          document.getElementById('cancel-edit').click();
          check(!editingMessage && input.value === 'Preserve my draft', 'Cancel edit lost draft');
          check(pendingAttachments[0] === '66666666-6666-4666-8666-666666666666', 'Cancel edit lost draft attachment');
          document.querySelector('.edit-btn').click(); input.value = 'Edited question'; send();
          check(messages.length === 1 && messages[0].content === 'Edited question' && input.value === 'Preserve my draft', 'Edit/resend retained old branch or lost draft');
          check(messages[0].attachments[0] === '55555555-5555-4555-8555-555555555555' && pendingAttachments[0] === '66666666-6666-4666-8666-666666666666', 'Edit mixed original and draft attachments');
          appendToken('Revised answer\n\n```js\nconst value = 2;\n```'); endStream(false);
          const pre = document.querySelector('pre'); pre.querySelector('.code-wrap-btn').click();
          check(pre.classList.contains('wrap') && pre.querySelector('.code-wrap-btn').getAttribute('aria-pressed') === 'true', 'Code wrap');
          openFind(); document.getElementById('find-input').value = 'value'; updateFind();
          check(findMatches.length === 1 && pre.querySelector('code').textContent === 'const value = 2;', 'Find corrupts code or misses match');
          closeFind(); check(!document.querySelector('.find-match'), 'Find close left markup');
          showShortcutHelp(); check(uiDialog.open && document.querySelectorAll('#shortcut-help tr').length >= 8, 'Shortcut help'); uiDialog.close();
          modelBtn.click(); const rect = modelDropdown.getBoundingClientRect();
          check(rect.bottom <= innerHeight && rect.top >= 0 && rect.bottom <= modelBtn.getBoundingClientRect().top, 'Composer picker must open upward in bounds'); closeModelPicker();
          setSystemAccessibility({reducedTransparency:true,increasedContrast:true,reducedMotion:true});
          check(document.documentElement.dataset.reduceTransparency === 'true' && document.documentElement.dataset.increaseContrast === 'true', 'Accessibility bridge');
          check(getComputedStyle(document.querySelector('.msg')).animationName === 'none', 'Reduce Motion did not stop animation');
          setSystemAccessibility({});
          if (!matchMedia('(prefers-reduced-motion: reduce)').matches)
            check(getComputedStyle(document.querySelector('.msg')).animationName === 'message-in', 'Message animation missing');
          return 'PASS';
        })()
        """#)
        require(ux as? String == "PASS", "Liquid Glass UI behavior")
        try await Task.sleep(nanoseconds: 150_000_000)
        require(page.uiSettingsSaved.last?["sendWithCommand"] as? Bool == true, "UI preference persistence bridge")
        let quick = try await view.evaluateJavaScript(#"""
        (() => {
          function check(ok, message) { if (!ok) throw new Error(message); }
          clearChat(); setScreenshotPrompt('Inspect this screenshot.\nExplain "why".');
          input.value = 'Do not send this draft';
          const draft = {id:'77777777-7777-4777-8777-777777777777',name:'draft.txt',size:20,kind:'text'};
          const shot = {id:'88888888-8888-4888-8888-888888888888',name:'Screenshot.png',size:100,kind:'image'};
          receiveAttachments([draft]);
          document.getElementById('quick-capture-btn').click(); const first = quickCaptureRequest.id;
          check(!messages.length && modelBtn.disabled && webBtn.disabled, 'Quickcapture sent before capture or left options unlocked');
          setAttachmentImporting(true); onQuickCaptureReady([shot], first);
          check(!messages.length, 'Quickcapture sent before native import finished');
          setAttachmentImporting(false);
          check(busy && messages.length === 1 && messages[0].attachments.length === 1 && messages[0].attachments[0] === shot.id,
            'Quickcapture must send only the new screenshot');
          check(messages[0].content === 'Inspect this screenshot.\nExplain "why".' && input.value === 'Do not send this draft' && pendingAttachments[0] === draft.id,
            'Quickcapture lost custom prompt or consumed draft');
          onQuickCaptureReady([shot], first); check(messages.length === 1, 'Duplicate capture sent twice');
          appendToken('Screenshot answer'); endStream(false);
          document.getElementById('quick-capture-btn').click(); const denied = quickCaptureRequest.id;
          onQuickCaptureError('Permission denied', denied, true);
          check(!quickCaptureRequest && !busy && messages.length === 2 && document.getElementById('capture-permission').style.display === 'block', 'Permission denial auto-sent or left capture stuck');
          document.getElementById('quick-capture-btn').click(); const cancelled = quickCaptureRequest.id;
          clearChat(); onQuickCaptureReady([shot], cancelled); setAttachmentImporting(false);
          check(!messages.length && !busy && !quickCaptureRequest, 'Clear did not cancel auto-send');
          receiveAttachments([draft]); check(!messages.length && !busy, 'Ordinary capture/import auto-sent');
          clearChat(); setScreenshotPrompt(null); return 'PASS';
        })()
        """#)
        require(quick as? String == "PASS", "Quickcapture flow")
        try await Task.sleep(nanoseconds: 150_000_000)
        require(page.quickCaptures.count == 3 && Set(page.quickCaptures).count == 3, "Quickcapture request correlation")
        print("PASS: SSE/UTF-8, citations, errors, existing parsers, WKWebView controls/links, bridge and native terminal handling")
        print("PASS: offline math, highlighted code/raw copy, sanitized Markdown, live render, attachment UI/history/retry")
        print("PASS: Clear chat resets stream, history, drafts, attachments and retries while preserving preferences")
        print("PASS: redesigned composer, appearance/text scaling, shortcuts, confirmation, edit/resend, find, code wrap, accessibility, upward picker")
        print("PASS: Quickcapture exactly-once send, ready/end ordering, prompt, draft preservation, permission failure and Clear cancellation")
        if CommandLine.arguments.contains("--snapshot") {
            _ = try await view.evaluateJavaScript(#"""
            clearChat();
            document.getElementById('hint').classList.remove('visible');
            sendText('Show surds, fractions, arrows, brackets and other math symbols.');
            appendToken('### Surds and fractions\n\n' +
              String.raw`\[\sqrt{12}=2\sqrt{3}\qquad\sqrt[3]{\frac{x+1}{x-1}}\qquad x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}\]` +
              '\n\n### Arrows and accents\n\n' +
              String.raw`\[\overrightarrow{AB}\qquad\widehat{ABC}\qquad\underbrace{x+y}_{n}\qquad\cancel{x}\]` +
              '\n\n### Matrices and operators\n\n' +
              String.raw`\[\left(\begin{matrix}1&2\\3&4\end{matrix}\right)\qquad\sum_{n=1}^{\infty}\frac1{n^2}\qquad\int_0^1 x^2\,dx\]`);
            endStream(false);
            document.getElementById('inp').value = '';
            receiveAttachments([{id:'snapshot-fixture',name:'question-paper.pdf',kind:'pdf',size:20480}]);
            document.getElementById('msgs').scrollTop = 0;
            """#)
            _ = try await view.callAsyncJavaScript("await document.fonts.ready; return true;", arguments: [:], in: nil, contentWorld: .page)
            for (name, width, height, appearance, empty) in [
                ("glass-conversation-dark", 800, 720, "dark", false),
                ("glass-conversation-light", 800, 720, "light", false),
                ("glass-compact", 420, 620, "dark", false),
                ("glass-large-text", 420, 620, "light", false),
                ("glass-empty", 800, 720, "light", true)
            ] {
                view.setFrameSize(NSSize(width: CGFloat(width), height: CGFloat(height)))
                _ = try await view.evaluateJavaScript("setUISettings({textScale:\(name == "glass-large-text" ? "2" : "1"),appearance:'\(appearance)',sendWithCommand:false});\(empty ? "clearChat();" : "")document.getElementById('msgs').scrollTop=0")
                try await Task.sleep(nanoseconds: 300_000_000)
                let layoutOK = try await view.evaluateJavaScript("document.documentElement.scrollWidth <= innerWidth && document.getElementById('msgs').clientHeight >= 100")
                require(layoutOK as? Bool == true, "Responsive layout lost readable conversation area: \(name)")
                let image = try await view.takeSnapshot(configuration: nil)
                if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                   let png = bitmap.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: ".build/checks/\(name).png"))
                }
            }
        }
        config.userContentController.removeAllScriptMessageHandlers()
        exit(0)
    }
}
