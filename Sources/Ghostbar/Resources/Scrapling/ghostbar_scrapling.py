"""Bounded, offline Scrapling extraction. Network policy remains in the Swift transport."""
import base64
import json
import signal
import sys
from importlib.metadata import version

from scrapling.parser import Selector

MAX_HTML = 2 * 1024 * 1024
MAX_INPUT = 3 * 1024 * 1024
EXCLUDED = (
    "ancestor::script or ancestor::style or ancestor::noscript or ancestor::nav or "
    "ancestor::header or ancestor::footer or ancestor::form or ancestor::svg or "
    "ancestor::aside or ancestor::*[@hidden or @aria-hidden='true']"
)


def text(node):
    values = node.xpath(f".//text()[not({EXCLUDED})]").getall()
    return " ".join(" ".join(values).split())


def extract(request):
    if request.get("mode") == "health":
        return {"scrapling": version("scrapling")}
    html = base64.b64decode(request.get("html_base64", ""), validate=True)
    if len(html) > MAX_HTML:
        raise ValueError("The web page exceeds the 2 MiB extraction limit.")
    # No adaptive storage, browser, network requests, or page-provided code execution.
    page = Selector(html, encoding="utf-8", adaptive=False, huge_tree=False)
    if request.get("mode") == "results":
        if page.css("form[action*='anomaly'], #challenge-form"):
            return {"error": "DuckDuckGo requires a human check. Search stopped; try later or turn Web off."}
        results = []
        for link in page.css("a.result__a")[:40]:
            href = link.attrib.get("href", "")
            if len(href.encode("utf-8")) > 4096:
                continue
            blocks = link.xpath("ancestor::*[contains(concat(' ',normalize-space(@class),' '),' result ')][1]")
            snippets = blocks[0].css(".result__snippet") if blocks else []
            results.append({"title": text(link)[:300], "href": href,
                            "snippet": text(snippets[0])[:1000] if snippets else ""})
        return {"results": results}
    if request.get("mode") == "page":
        roots = page.css("main, article")
        root = roots[0] if roots else page
        blocks, size = [], 0
        for node in root.css("h1, h2, h3, p, li, pre, td"):
            value = text(node)
            if not value:
                continue
            blocks.append(value[:max(0, 6000 - size)])
            size += len(value) + 1
            if size >= 6000:
                break
        return {"text": "\n".join(blocks)[:6000]}
    raise ValueError("Unknown extraction operation.")


def main():
    signal.alarm(10)
    raw = sys.stdin.buffer.read(MAX_INPUT + 1)
    if len(raw) > MAX_INPUT:
        raise ValueError("The extraction input exceeds its limit.")
    result = extract(json.loads(raw))
    sys.stdout.write(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # Never echo untrusted HTML, arguments, environment, or tracebacks into the UI.
        sys.stdout.write(json.dumps({"error": "Scrapling could not extract this page."}))
        sys.exit(1)
