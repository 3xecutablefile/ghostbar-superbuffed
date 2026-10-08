// Node.js; vendor.cjs; extract pinned browser assets from an npm install directory.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const install = path.resolve(process.argv[2] || '.');
const packages = [
  ['marked', '18.0.14', [['lib/marked.umd.js', 'marked.umd.js'], ['LICENSE', 'marked.LICENSE']]],
  ['dompurify', '3.4.16', [['dist/purify.min.js', 'purify.min.js'], ['LICENSE', 'dompurify.LICENSE'], ['LICENSE-MPL', 'dompurify.LICENSE-MPL']]],
  ['katex', '0.19.0', [['dist/katex.min.js', 'katex.min.js'], ['dist/katex.min.css', 'katex.min.css'], ['LICENSE', 'katex.LICENSE']]],
  ['@highlightjs/cdn-assets', '11.12.0', [['highlight.min.js', 'highlight.min.js'], ['styles/github-dark.min.css', 'highlight-github-dark.min.css'], ['LICENSE', 'highlight.LICENSE']]],
];
const lock = JSON.parse(fs.readFileSync(path.join(install, 'package-lock.json')));
const provenance = {registry: 'https://registry.npmjs.org', packages: []};
fs.mkdirSync(path.join(__dirname, 'fonts'), {recursive: true});
for (const [name, version, files] of packages) {
  const root = path.join(install, 'node_modules', name);
  const metadata = JSON.parse(fs.readFileSync(path.join(root, 'package.json')));
  if (metadata.version !== version) throw Error('Version mismatch: ' + name);
  if (name === 'katex') {
    for (const font of fs.readdirSync(path.join(root, 'dist/fonts')).filter(name => name.endsWith('.woff2')).sort()) {
      files.push(['dist/fonts/' + font, 'fonts/' + font]);
    }
  }
  const locked = Object.entries(lock.packages).find(([key]) => key === 'node_modules/' + name || key.endsWith('/node_modules/' + name))[1];
  const entry = {name, version, license: metadata.license, repository: metadata.repository,
    tarball: locked.resolved, integrity: locked.integrity, files: []};
  if (name === 'katex') entry.fontLicense = {license: 'OFL-1.1', notice: 'katex-fonts.OFL',
    source: 'Copyright and license from the bundled WOFF2 name records (IDs 0, 13, 14).'};
  for (const [source, destination] of files) {
    let bytes = fs.readFileSync(path.join(root, source));
    let transformation;
    if (destination.endsWith('.js') && /\/\/# sourceMappingURL=/.test(bytes.toString())) {
      bytes = Buffer.from(bytes.toString().replace(/^\/\/# sourceMappingURL=.*(?:\n|$)/gm, ''));
      transformation = 'Remove source map URL; no runtime or developer-tools resource requests.';
    }
    if (destination === 'katex.min.css') {
      let count = 0;
      bytes = Buffer.from(bytes.toString().replace(/src:[^;}]+/g, declaration => {
        const woff2 = declaration.match(/url\([^)]*\.woff2\)\s*format\(["']woff2["']\)/);
        if (!woff2) throw Error('Unrecognized font declaration');
        count++;
        return 'src:' + woff2[0];
      }));
      if (count !== 20) throw Error('Expected 20 KaTeX font faces, got ' + count);
      transformation = 'Keep WOFF2 sources; remove WOFF/TTF fallbacks. RichContent.swift embeds these fonts as data URLs (macOS 13+).';
    }
    fs.writeFileSync(path.join(__dirname, destination), bytes);
    entry.files.push({source, bundled: destination, sha256: crypto.createHash('sha256').update(bytes).digest('hex'), ...(transformation ? {transformation} : {})});
  }
  provenance.packages.push(entry);
}
fs.writeFileSync(path.join(__dirname, 'PROVENANCE.json'), JSON.stringify(provenance, null, 2) + '\n');
console.log('Vendored four pinned packages, licenses, and 20 WOFF2 fonts.');
