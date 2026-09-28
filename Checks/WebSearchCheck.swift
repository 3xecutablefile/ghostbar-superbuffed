// Swift 5.9; WebSearchCheck.swift; macOS parser and actual WKWebView regression check.
import Foundation
import WebKit
import AppKit

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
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
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "sendMessage", let body = message.body as? [String: Any] { sent.append(body) }
        if message.name == "openSource", let url = message.body as? String { opened.append(url) }
        if message.name == "openCaptureSettings" { captureSettingsOpened = true }
        if message.name == "setAlwaysOnTop", let enabled = message.body as? Bool { pinChanges.append(enabled) }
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
    @MainActor static func main() async throws {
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

        _ = NSApplication.shared
        let page = Page(), config = WKWebViewConfiguration()
        for name in ["sendMessage", "loadModels", "checkWhisper", "initModel", "openSource", "stopStream",
                     "closeWindow", "openSettings", "startRecording", "stopRecording", "captureScreen", "clearScreenshot", "openCaptureSettings", "setAlwaysOnTop"] {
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
          setAlwaysOnTopState(false);
          const pin = document.getElementById('pin-btn');
          check(pin.textContent === 'Pin: off' && pin.getAttribute('aria-pressed') === 'false', 'Saved pin state');
          pin.click();
          check(pin.textContent === 'Pin: on' && pin.getAttribute('aria-pressed') === 'true', 'Pin enabled state');
          pin.click();
          check(pin.textContent === 'Pin: off', 'Pin disabled state');
          check(webBtn.disabled, 'Search must start unavailable');
          setWebSearchAvailable(true);
          receiveModels(['gpt-6-astra'], 'openai');
          webBtn.click();
          check(webBtn.getAttribute('aria-pressed') === 'true', 'Toggle state');
          sendText('Find café documentation');
          check(webBtn.disabled && busy, 'Search locked during request');
          appendToken('See [the source](https://example.com/source?a=1&b=2).');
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
          check(!hasScreenshot && !screenshotBtn.disabled, 'Denied capture falsely attached');
          check(document.getElementById('capture-permission').style.display === 'block', 'Missing permission guidance');
          document.getElementById('capture-settings-btn').click();
          onScreenshotCaptured();
          check(document.getElementById('capture-permission').style.display === 'none', 'Successful capture retained permission error');
          clearScreenshotUI();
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
        print("PASS: SSE/UTF-8, citations, errors, existing parsers, WKWebView controls/links, bridge and native terminal handling")
        config.userContentController.removeAllScriptMessageHandlers()
        exit(0)
    }
}
