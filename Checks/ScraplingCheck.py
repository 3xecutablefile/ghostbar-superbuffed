"""Exercise the actual bundled Scrapling helper, not a mocked parser."""
import base64
import json
from pathlib import Path
import platform
import subprocess

ROOT = Path(__file__).resolve().parents[1]
ARCH = "arm64" if platform.machine() == "arm64" else "x86_64"
PYTHON = ROOT / f".build/scrapling-runtime/{ARCH}/bin/python3.12"
HELPER = ROOT / "Sources/Ghostbar/Resources/Scrapling/ghostbar_scrapling.py"


def call(mode, html=b""):
    return subprocess.run([str(PYTHON), "-I", "-B", str(HELPER)],
                          input=json.dumps({"mode": mode, "html_base64": base64.b64encode(html).decode()}).encode(),
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=15)


assert json.loads(call("health").stdout) == {"scrapling": "0.5.2"}
html = "<html><body><main><h1>Café</h1><p>One <b>bold</b> line.<span hidden>secret</span></p><nav><p>Navigation</p></nav><script>throw 1</script><p aria-hidden='true'>Hidden</p></main></body></html>".encode()
assert json.loads(call("page", html).stdout) == {"text": "Café\nOne bold line."}
search = b"<html><div class='result'><a class='result__a' href='https://example.com'>Title &amp; details</a><span class='result__snippet'>Useful <b>snippet</b>.</span></div></html>"
assert json.loads(call("results", search).stdout)["results"] == [
    {"title": "Title & details", "href": "https://example.com", "snippet": "Useful snippet ."}
]
assert "human check" in json.loads(call("results", b"<form id='challenge-form'></form>").stdout)["error"]
assert len(json.loads(call("page", ("<p>" + "x" * 10000 + "</p>").encode()).stdout)["text"]) == 6000
invalid = call("unknown", b"<p>untrusted input</p>")
assert invalid.returncode != 0 and json.loads(invalid.stdout) == {"error": "Scrapling could not extract this page."}
assert b"untrusted input" not in invalid.stdout + invalid.stderr
print("PASS: actual bundled Scrapling version, CSS extraction, Unicode, hidden content, human checks, bounds and safe errors")
