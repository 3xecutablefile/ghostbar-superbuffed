import WebKit

class StreamDelegate: NSObject, URLSessionDataDelegate {
    let webView: WKWebView
    let parser:  StreamParser
    let isCurrent: () -> Bool
    var decoder: StreamDecoder
    var errorBody = Data()
    var httpError: String? = nil
    private var finalized = false

    init(webView: WKWebView, parser: StreamParser, isCurrent: @escaping () -> Bool) {
        self.webView = webView; self.parser = parser
        self.isCurrent = isCurrent
        self.decoder = StreamDecoder(isSSE: parser.isSSE)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            httpError = "HTTP \(http.statusCode)"
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finalized else { return }
        if httpError != nil {
            errorBody.append(contentsOf: data.prefix(max(0, 8192 - errorBody.count)))
            return
        }
        deliver(decoder.feed(data))
        if parser.isComplete { finish(session, error: nil) }
    }

    private func deliver(_ lines: [String]) {
        for line in lines {
            if let token = parser.token(from: line) {
                DispatchQueue.main.async {
                    guard self.isCurrent() else { return }
                    self.webView.evaluateJavaScript("appendToken(\(jsonString([token]))[0])", completionHandler: nil)
                }
            }
            if parser.isComplete { break }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(session, error: error)
    }

    private func finish(_ session: URLSession, error: Error?) {
        guard !finalized else { return }
        finalized = true
        if httpError == nil { deliver(decoder.finish()) }
        var msg = error?.localizedDescription ?? parser.errorMessage
        if let e = httpError {
            let body = (try? JSONSerialization.jsonObject(with: errorBody)) as? [String: Any]
            let detail = ((body?["error"] as? [String: Any])?["message"] as? String
                ?? String(data: errorBody, encoding: .utf8) ?? "").prefix(500)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            msg = detail.isEmpty ? e : "\(e): \(detail)"
        }
        let sourceJSON = (try? String(data: JSONSerialization.data(withJSONObject: parser.sources), encoding: .utf8)) ?? "[]"
        session.invalidateAndCancel()
        DispatchQueue.main.async {
            guard self.isCurrent() else { return }
            if let m = msg {
                self.webView.evaluateJavaScript("appendToken(\(jsonString(["\n\n" + m]))[0])", completionHandler: nil)
            }
            self.webView.evaluateJavaScript("receiveSources(\(sourceJSON));endStream(\(msg != nil))", completionHandler: nil)
        }
    }
}
