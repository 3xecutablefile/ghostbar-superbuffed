// Node.js 22+; check.cjs; offline assertions (jsdom is a check-only dependency).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const {JSDOM} = require('jsdom');
const dom = new JSDOM('<!doctype html><main></main>', {runScripts: 'outside-only'});
const {window} = dom;
for (const name of ['marked.umd.js', 'purify.min.js', 'katex.min.js', 'highlight.min.js', 'rich-content.js']) {
  window.eval(fs.readFileSync(path.join(__dirname, name), 'utf8'));
}
const root = window.document.querySelector('main');
const render = src => { root.innerHTML = window.renderMarkdown(src); return root; };
const count = selector => root.querySelectorAll(selector).length;
const cases = [
  ['$x^2 + y_1$', 1], [String.raw`\(\frac{1}{2}\)`, 1],
  [String.raw`\[\begin{aligned}a &= b \\ c &= d\end{aligned}\]`, 1],
  ['$$\nx^2\n$$', 1], ['Before $$x$$ after', 1],
  ['**Equation $x_i$** and _another $y$_', 2],
  ['- $x$\n  - $y$\n\n> $$z$$', 3],
  [String.raw`Escaped \$x\$ and \\(x\\)`, 0],
  ['Prices $5 and $10; US$20.00; $1,000–$2,000.', 0],
  ['Cost $5.00. Then $x + 1$.', 1],
  ['`$x$` and ``\\(y\\)``', 0],
  ['    $x$\n    \\(y\\)', 0],
  ['```tex\n\\[x\\]\n$y$\n```', 0],
  ['- Item\n\n  ```tex\n  $x$\n  ```\n\n  $y$', 1],
  ['> ```tex\n> $x$\n> ```\n>\n> $y$', 1],
  ['| $|x|$ | Result |\n| :--- | ---: |\n| **$|y|$** | $a_b$ |', 3],
  [String.raw`\(unfinished`, 0],
];
for (const [source, expected] of cases) {
  render(source);
  assert.equal(count('.katex'), expected, source + '\n' + root.innerHTML);
  assert.equal(count('.render-fallback'), 0, source);
}
assert.equal(render(String.raw`\(unfinished`).textContent.trim(), String.raw`\(unfinished`);
render('| Equation | Text |\n| --- | --- |\n| $|x|$ | `a\\|b` |');
assert.equal(count('tbody td'), 2);
assert.equal(root.querySelector('code').textContent, 'a|b');
assert.equal(count('math semantics annotation'), 1);
render('- [x] Done\n- [ ] Next\n\n1. One\n2. Two');
assert.equal(count('input[type=checkbox][disabled]'), 2);
assert.equal(count('input[checked]'), 1);
assert.equal(count('ol li'), 2);

const rawCode = 'const x = "<img src=x onerror=alert(1)> & $y$";\n\t// café ☃';
render('```js\n' + rawCode + '\n```');
assert.equal(root.querySelector('pre').dataset.language, 'javascript');
assert.equal(root.querySelector('code').textContent, rawCode);
assert.ok(count('.hljs-keyword'));
render('```unknown-lang\n' + rawCode + '\n```');
assert.equal(root.querySelector('pre').dataset.language, 'unknown-lang');
assert.equal(root.querySelector('code').textContent, rawCode);
assert.equal(count('code span'), 0);
for (const [language, canonical] of [['c++', 'cpp'], ['py', 'python'], ['html', 'xml'], ['yml', 'yaml']]) {
  render('```' + language + '\nx\n```');
  assert.equal(root.querySelector('pre').dataset.language, canonical);
}
render('```js\n' + 'a'.repeat(100001) + '\n```');
assert.equal(root.querySelector('code').textContent.length, 100001);

for (const source of [
  '<img src="https://example.com/pixel" onerror="alert(1)">',
  '<script>alert(1)</script><style>@import "https://example.com/x"</style>',
  '<svg><a xlink:href="javascript:alert(1)">x</a></svg>',
  '<iframe src="https://example.com"></iframe><video poster="https://example.com/x"></video>',
  '<input autofocus onfocus=alert(1)><a href="file:///etc/passwd">x</a>',
  '![remote](https://example.com/pixel) ![inline](data:image/svg+xml,test)',
  '[bad](javascript:alert%281%29) [file](file:///etc/passwd) [relative](/path) [scheme](//example.com)',
  String.raw`$\includegraphics{https://example.com/pixel}$`,
  String.raw`$\href{javascript:alert(1)}{x}$`,
  String.raw`$\htmlStyle{background-image:url(https://example.com/pixel)}{x}$`,
]) {
  render(source);
  assert.equal(count('img,script,style,iframe,svg a,video,source,object,embed,input:not([disabled])'), 0, source);
  for (const element of root.querySelectorAll('*')) {
    for (const attr of element.attributes) {
      assert.ok(!/^on|^(?:src|srcset|poster|xlink:href)$/i.test(attr.name), source);
      if (attr.name === 'href') assert.match(attr.value, /^https?:\/\//);
      if (attr.name === 'style') assert.ok(!/url\s*\(/i.test(attr.value), source);
    }
  }
}
render('[HTTP](http://example.com) [HTTPS](https://example.com/a?b=1&c=2) ![image](https://example.com/pixel)');
assert.equal(count('a[href]'), 3);
assert.equal(count('img'), 0);
for (const source of [String.raw`$\frac{$`, String.raw`\(\frac{x}{2\)`, String.raw`$\unknown{x}$`, String.raw`$\def\a{\a}\a$`]) {
  render(source);
  assert.equal(count('.math-error'), 1, source);
  assert.equal(root.querySelector('.math-error').textContent, source);
}
render(String.raw`$\rule{500em}{500em}$`);
for (const style of root.querySelectorAll('[style]')) assert.ok(!/500em/.test(style.getAttribute('style')));
render(String.raw`$\gdef\leak{42}\leak$`);
render(String.raw`$\leak$`);
assert.equal(count('.math-error'), 1, 'Macros must not persist between equations');
const provenance = JSON.parse(fs.readFileSync(path.join(__dirname, 'PROVENANCE.json')));
for (const pkg of provenance.packages) for (const file of pkg.files) {
  assert.equal(crypto.createHash('sha256').update(fs.readFileSync(path.join(__dirname, file.bundled))).digest('hex'), file.sha256, file.bundled);
}
dom.window.close();
console.log('Offline Markdown/math/code/security and vendor-integrity assertions passed.');
