#!/usr/bin/env python3
"""Run the extraction shipped inside a relocated/signed app, without launching its UI."""
import base64
import json
from pathlib import Path
import platform
import subprocess
import sys

app = Path(sys.argv[1])
resources = app / "Contents/Resources"
helpers = list((resources / "Ghostbar_Ghostbar.bundle").rglob("ghostbar_scrapling.py"))
assert len(helpers) == 1, "Missing or duplicate Scrapling helper"
native = "arm64" if platform.machine() == "arm64" else "x86_64"
for arch in ["arm64", "x86_64"]:
    runtime = resources / "ScraplingRuntime" / arch
    assert (runtime / "bin/python3.12").is_file(), "Missing bundled Python architecture"
    assert json.loads((runtime / "ghostbar-runtime.json").read_text())["python"] == "3.12.16"
python = resources / "ScraplingRuntime" / native / "bin/python3.12"
for request, expected in [
    ({"mode": "health"}, {"scrapling": "0.5.2"}),
    ({"mode": "page", "html_base64": base64.b64encode(b"<html><main><p>Packaged extraction works.</p></main></html>").decode()},
     {"text": "Packaged extraction works."}),
]:
    result = subprocess.run([str(python), "-I", "-B", str(helpers[0])], input=json.dumps(request).encode(),
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20, check=True)
    assert json.loads(result.stdout) == expected, "Packaged Scrapling returned incorrect extraction"
print("PASS: signed, relocated Scrapling runtime and extraction")
