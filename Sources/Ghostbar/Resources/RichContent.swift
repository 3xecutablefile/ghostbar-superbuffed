// Swift 5.9; RichContent.swift; self-contained WKWebView assets on macOS 13+.
import Foundation

/// Insert once inside the document head, before scripts that call renderMarkdown.
func richContentHead() -> String { RichContentAssets.head }

func chatLayoutHTML() -> String { (try? RichContentAssets.text("chat-layout.html")) ?? "<p>Chat layout is missing. Reinstall Ghostbar.</p>" }
func chatUIStyles() -> String { "<style>\((try? RichContentAssets.text("chat-ui.css")) ?? "")</style>" }
func chatUIScript() -> String {
    let script = (try? RichContentAssets.text("chat-ui.js")) ?? ""
    return "<script>\(script.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive))</script>"
}

private enum RichContentAssets {
    static let root: URL = {
        #if SWIFT_PACKAGE
        // SwiftPM's generated macOS accessor searches beside Bundle.main, not
        // Contents/Resources. Prefer the copied app resource bundle explicitly.
        let packaged = Bundle.main.resourceURL.flatMap {
            Bundle(url: $0.appendingPathComponent("Ghostbar_Ghostbar.bundle"))
        }
        return (packaged ?? Bundle.module).resourceURL!.appendingPathComponent("WebAssets", isDirectory: true)
        #else
        // Standalone swiftc checks run from the checkout without a SwiftPM bundle.
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("WebAssets", isDirectory: true)
        #endif
    }()

    static func text(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    static let head: String = {
        do {
            var mathCSS = try text("katex.min.css")
            let fonts = try FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("fonts"), includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "woff2" }
            for font in fonts {
                let base64 = try Data(contentsOf: font).base64EncodedString()
                mathCSS = mathCSS.replacingOccurrences(of: "url(fonts/\(font.lastPathComponent))",
                    with: "url(data:font/woff2;base64,\(base64))")
            }
            guard fonts.count == 20, !mathCSS.contains("url(fonts/") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let css = mathCSS + "\n" + (try text("highlight-github-dark.min.css"))
                + "\n" + (try text("rich-content.css"))
            let scripts = try ["marked.umd.js", "purify.min.js", "katex.min.js",
                               "highlight.min.js", "rich-content.js"].map { name in
                // HTML parses script end tags even inside JS string literals.
                let script = try text(name).replacingOccurrences(of: "</script", with: "<\\/script",
                    options: .caseInsensitive)
                return "<script>\(script)\n</script>"
            }.joined(separator: "\n")
            return "<style>\(css)</style>\n\(scripts)"
        } catch {
            NSLog("Ghostbar rich content assets unavailable: %@", error.localizedDescription)
            // Keep chat readable if packaging is damaged; never try a CDN fallback.
            return #"<script>window.renderMarkdown=function(src){var pre=document.createElement('pre');pre.textContent=String(src??'');return pre.outerHTML;};</script>"#
        }
    }()
}
