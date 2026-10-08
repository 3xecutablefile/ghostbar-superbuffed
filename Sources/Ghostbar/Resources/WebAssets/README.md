# Offline Rich Content

`RichContent.swift` exposes `func richContentHead() -> String`. Insert its result
once inside `<head>`, before the chat script. It embeds all styles, five scripts,
and all 20 WOFF2 fonts; no CDN, font request, source-map request, or runtime npm
installation is involved. The head string is cached for the process lifetime.

## Integration Contract

- `window.renderMarkdown(src)` is synchronous and returns sanitized HTML. Assign
  it to the message body, then add the host's code-copy/download controls.
- The host message body uses `.body.rendered` for the accompanying CSS.
- Fenced and indented code produce `<pre data-language="…"><code
  class="hljs language-…">…</code></pre>`. `pre.dataset.language` is the canonical
  language or the bounded, escaped unknown identifier. Read `code.textContent`
  for copy/download: highlighting preserves Marked's code text, including Unicode,
  indentation, and internal line breaks. Marked normalizes source CRLF and removes
  the structural newline immediately before a closing fence. There is no language
  autodetection and no control markup inside `<code>`.
- Common aliases include js/jsx, ts/tsx, py, rb, rs, sh/zsh, c++/cc, c#/cs,
  html/svg/vue, yml, objc, kt, md, and txt. The bundled highlight.js common build
  has 36 languages; unbundled languages render escaped plain text with their label.
  Fences over 100,000 UTF-16 code units also stay plain, preserving their content.
- GFM tables, nested lists, task checkboxes, emphasis, quotes, links, and fenced
  code use Marked. Raw HTML is rendered as inert text before DOMPurify sees it.
  Images render as labeled HTTP(S) links or text, never `<img>`. Only absolute
  HTTP(S) links receive `href`; the native host decides how to open them.
- `\[...\]`, `\(...\)`, `$$...$$`, and `$...$` become math tokens before Marked's
  default inline parsing. Block display math is tokenized before block parsing.
  Table math pipes are masked before GFM cell splitting, using Marked's inline
  code/token boundaries. Fences, code spans, and indented code remain literal.
- Single-dollar math stays on one line, requires non-whitespace inner boundaries,
  cannot open after an alphanumeric/underscore/dollar, and cannot close before a
  digit/dollar. This preserves ordinary `$5 and $10` prices and escaped dollars.
  Use `\(...\)` when dollar notation is ambiguous.
- KaTeX uses `trust: false`, `maxExpand: 1000`, `maxSize: 20`, isolated macros,
  and HTML plus accessible MathML. Equations over 16,384 UTF-16 code units or with
  parse errors show escaped original math. Unfinished backslash openers stay visible.
- DOMPurify runs last. Generated MathML/SVG and necessary KaTeX inline layout
  styles survive; executable content, image/media sources, IDs, and names do not.
  Non-URL SVG geometry and MathML layout attributes are explicitly exempted from
  the HTTP(S)-only URI rule so radicals, arrows, accents, and tall delimiters retain
  their paths and dimensions. URL-bearing attributes are not exempted.

## Packaging

`Package.swift` copies this directory as `Resources/WebAssets`. `build.sh` copies
the architecture-independent `Ghostbar_Ghostbar.bundle` from the arm64 SwiftPM
output into `Ghostbar.app/Contents/Resources` before signing, and compares that
bundle against the mounted DMG copy during release verification.

On Apple Swift 6.2.1, the generated `Bundle.module` accessor searches
`Bundle.main.bundleURL/Ghostbar_Ghostbar.bundle`, then the absolute build path;
it does not search `Contents/Resources`. `RichContent.swift` therefore checks the
packaged resource bundle first and uses `Bundle.module` for normal SwiftPM runs.
Standalone `swiftc` checks use `#filePath` to find the adjacent checkout assets.
Add `Sources/Ghostbar/Resources/RichContent.swift` to any manual chat check command.

## Pins and Licenses

| Asset | Version | License |
| --- | --- | --- |
| marked | 18.0.14 | MIT |
| DOMPurify | 3.4.16 | Apache-2.0 or MPL-2.0 |
| KaTeX JavaScript/CSS | 0.19.0 | MIT |
| KaTeX fonts | From KaTeX 0.19.0 | SIL OFL-1.1 |
| highlight.js common + GitHub dark theme | 11.12.0 | BSD-3-Clause |

Upstream license files are beside the assets. `katex-fonts.OFL` contains the font
copyright/reserved-name notices from the shipped WOFF2 metadata and the OFL text.
`PROVENANCE.json` records upstream repositories, exact npm tarball URLs and
integrity values, output SHA-256 hashes, and the small distribution changes:
removing source-map URLs and redundant KaTeX WOFF/TTF CSS sources. Font binaries
are unchanged. The existing marked 18.0.14 distribution was reused.

To regenerate assets explicitly (network needed only for this maintenance step):

```sh
vendor_dir="$(mktemp -d)"
npm install --prefix "$vendor_dir" --ignore-scripts --no-audit --no-fund \
  marked@18.0.14 dompurify@3.4.16 katex@0.19.0 @highlightjs/cdn-assets@11.12.0
node Sources/Ghostbar/Resources/WebAssets/vendor.cjs "$vendor_dir"
```

## Checks

The assertion script needs Node.js 22+ and the check-only `jsdom@29.1.1` package.
It loads the shipped files, checks rendering/security boundaries, raw code,
math limits, and every vendor hash. Neither Node nor jsdom ships as a dependency.

```sh
check_dir="$(mktemp -d)"
npm install --prefix "$check_dir" --ignore-scripts --no-audit --no-fund jsdom@29.1.1
NODE_PATH="$check_dir/node_modules" node Sources/Ghostbar/Resources/WebAssets/check.cjs
swift build -c release
bash -n build.sh
```

Verified locally: assertion script; standalone `swiftc` head generation; execution
of the generated head in jsdom; release compilation; and a CLI-only macOS bundle
probe with `Bundle.module` deliberately made fatal to prove the packaged lookup
does not rely on the checkout. That probe generated an 858 KB self-contained head
with 20 embedded fonts. The actual WKWebView integration check belongs to the host
chat change. No Ghostbar launch, installation, or release packaging was performed.
