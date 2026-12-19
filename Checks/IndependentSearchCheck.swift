// Offline retrieval fixtures; --live additionally makes one real search, without credentials.
import Foundation

private func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
    if !value() { throw WebSearchError(message) }
}

@main
struct IndependentSearchCheck {
    static func main() async {
        do { try await run() }
        catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }

    static func run() async throws {
        let html = """
        <!doctype html><html><body>
        <div class="result results_links"><h2><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa%3Fx%3D1%26y%3D2">Café &amp; evidence</a></h2>
        <a class="result__snippet">A <b>useful</b> snippet &amp; details.</a></div>
        <div class="result"><a class="result__a" href="https://example.com/a?x=1&amp;y=2#section">Duplicate</a></div>
        <div class="result"><a class="result__a" href="javascript:alert(1)">Script</a></div>
        <div class="result"><a class="result__a" href="http://127.0.0.1/private">Private</a></div>
        <div class="result"><a class="result__a" href="https://example.org/unavailable">Unavailable page</a><span class="result__snippet">Snippet retained.</span></div>
        <div class="result"><a class="result__a" href="https://example.net/plain">Plain text</a></div>
        <div class="result"><a class="result__a" href="https://example.edu/extra">Extra result</a></div>
        </body></html>
        """
        let data = Data(html.utf8)
        let results = try await WebSearchHTML.results(data)
        try require(results.count == 4, "Search extraction, deduplication or unsafe-link filtering failed")
        try require(results[0].title == "Café & evidence", "Unicode/entity title decoding failed")
        try require(results[0].url.absoluteString == "https://example.com/a?x=1&y=2", "Search redirect URL decoding failed")
        try require(results[0].snippet == "A useful snippet & details.", "Search snippet extraction failed")
        let article = Data("<html><body><nav>Navigation</nav><main><h1>Evidence</h1><p>Actual <b>page</b> content.</p><script>untrusted()</script><p hidden>Hidden</p><footer>Footer</footer></main></body></html>".utf8)
        let text = try await WebSearchHTML.pageText(article)
        try require(text == "Evidence\nActual page content.", "Page extraction retained markup or chrome")
        for raw in ["file:///etc/passwd", "https://user:password@example.com", "http://localhost/x", "http://10.0.0.1", "http://[::1]/", "https://example.com:8080", "http://169.254.169.254/latest", "http://192.168.1.1"] {
            try require(!PublicWebLoader.allowedURL(URL(string: raw)!), "Accepted unsafe URL")
        }
        do {
            _ = try await WebSearchHTML.results(Data("<html><body><form id='challenge-form' action='/anomaly.js'>Human check</form></body></html>".utf8))
            throw WebSearchError("Challenge page accepted")
        } catch let error as WebSearchError {
            try require(error.message.contains("human check"), "Human check did not produce actionable failure")
        }
        let service = WebSearchService { url in
            if url.host == "html.duckduckgo.com" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
                try require(query == "Café & Swift?", "Search query not encoded correctly")
                return WebSearchPage(data: data, url: url, mimeType: "text/html")
            }
            if url.host == "example.org" { throw URLError(.timedOut) }
            if url.host == "example.net" { return WebSearchPage(data: Data("Plain evidence".utf8), url: url, mimeType: "text/plain") }
            try require(url.host == "example.com", "Retrieved more than the first three pages")
            return WebSearchPage(data: article, url: url, mimeType: "text/html")
        }
        let fast = WebSearchService { url in
            precondition(url.host == "html.duckduckgo.com", "Voice fetched an article")
            return WebSearchPage(data: data, url: url, mimeType: "text/html")
        }
        let voice = try await fast.search(query: "Café & Swift?", snippetsOnly: true)
        try require(voice.sources.count == 4 && voice.sources.allSatisfy { $0.text.isEmpty } && !voice.sources[0].snippet.isEmpty, "Voice lost snippets")
        let mixed = WebSearchService { url in
            if url.host == "html.duckduckgo.com" { return WebSearchPage(data: data, url: url, mimeType: "text/html") }
            if url.host == "example.org" { try await Task.sleep(nanoseconds: 5_000_000_000) }
            return WebSearchPage(data: Data("Fast page".utf8), url: url, mimeType: "text/plain")
        }
        let bounded = try await mixed.search(query: "test", pageBudgetMS: 200)
        try require(bounded.sources[0].text == "Fast page" && bounded.sources[1].text.isEmpty && bounded.sources[1].snippet == "Snippet retained." && bounded.sources[2].text == "Fast page", "Page deadline lost fast evidence or slow source snippet")
        let result = try await service.search(query: "  Café & Swift?  ")
        try require(result.sources.count == 4 && result.sources[0].text == text, "Search lost source ordering or page text")
        try require(result.sources[1].text.isEmpty && result.sources[1].snippet == "Snippet retained.", "Page failure lost snippet")
        try require(result.sources[2].text == "Plain evidence" && result.sources[3].text.isEmpty, "Retrieval limits or plain-text handling failed")
        try require(result.context.contains("Search result only; page not retrieved"), "Context failed to distinguish snippets from retrieved pages")
        let noResults = WebSearchService { url in WebSearchPage(data: Data("<html><body>No results</body></html>".utf8), url: url, mimeType: "text/html") }
        do { _ = try await noResults.search(query: "none"); throw WebSearchError("Empty results accepted") }
        catch let error as WebSearchError { try require(error.message.contains("No usable web results"), "Empty results fell back silently") }
        do { _ = try await service.search(query: "  "); throw WebSearchError("Empty query accepted") }
        catch let error as WebSearchError { try require(error.message.contains("Type a search question"), "Empty query was sent") }
        let cancelled = Task { () -> WebSearchResult in
            let service = WebSearchService { url in
                try await Task.sleep(nanoseconds: 60_000_000_000)
                return WebSearchPage(data: data, url: url, mimeType: "text/html")
            }
            return try await service.search(query: "cancel")
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; throw WebSearchError("Cancellation ignored") }
        catch is CancellationError {}
        let parserTask = Task { try await ScraplingBridge.parse(Data(("<html><p>" + String(repeating: "content ", count: 100_000) + "</p></html>").utf8), mode: "page") }
        try await Task.sleep(nanoseconds: 10_000_000)
        let stoppedAt = Date()
        parserTask.cancel()
        do { _ = try await parserTask.value; throw WebSearchError("Scrapling parser cancellation ignored") }
        catch is CancellationError {}
        try require(Date().timeIntervalSince(stoppedAt) < 3, "Stopping Scrapling waited for its timeout")
        print("PASS: independent search extraction, query encoding, snippets, bounds, URL filtering, human checks and cancellation")
        if CommandLine.arguments.contains("--live") {
            let live = try await WebSearchService().search(query: "Swift programming language documentation")
            try require(!live.sources.isEmpty, "Live search returned no sources")
            try require(live.sources.contains { !$0.text.isEmpty }, "Live search returned snippets only")
            print("PASS: live search returned \(live.sources.count) sources, \(live.sources.filter { !$0.text.isEmpty }.count) pages extracted")
            for source in live.sources { print(source.url.absoluteString) }
        }
    }
}
