# Bundled Scrapling extraction

Ghostbar uses **Scrapling 0.5.2**, not a native substitute. The helper imports
`scrapling.parser.Selector` and uses its CSS/XPath and text extraction APIs for
both search result pages and retrieved website HTML.

The Swift transport still owns DNS-pinned public HTTP(S) retrieval, redirects,
timeouts and download limits. Scrapling receives only bounded HTML via stdin,
never provider keys or account configuration. Browser/stealth extras are not
installed. The parser runs offline, with adaptive storage disabled, in isolated
Python mode, and returns bounded JSON. Missing/broken runtime errors are surfaced;
there is no silent replacement parser.

## Reproducible runtime

`scripts/prepare_scrapling.py` downloads the pinned CPython 3.12.16 standalone
release (20261201), validates its SHA-256 and installs the exact parser dependencies
in `requirements.lock` using wheel hashes. It prepares independent macOS 13+
Apple Silicon and Intel runtimes. `build.sh` bundles and signs both, including
Python shared libraries and native extensions. Released apps require no Python,
pip, package installation or first-launch dependency download.

Source builds/checks prepare their own ignored `.build/scrapling-runtime` directory.
The script does not install into a user's Python environment. Dependency licenses
are retained in each runtime's package metadata, alongside CPython's license files.

## Upstream provenance

- Scrapling documentation: https://scrapling.readthedocs.io/en/latest/
- Distribution: https://pypi.org/project/scrapling/0.5.2/
- CPython archives: https://github.com/astral-sh/python-build-standalone/releases/tag/20261201
- Download URLs/checksums are pinned in `scripts/prepare_scrapling.py`.
- Wheel versions/checksums are pinned in `requirements.lock`.
