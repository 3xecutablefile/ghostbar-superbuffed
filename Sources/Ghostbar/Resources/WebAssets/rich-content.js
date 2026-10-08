// JavaScript; rich-content.js; offline Markdown rendering in macOS 13+ WKWebView.
(() => {
  'use strict';
  const escapeHTML = value => String(value).replace(/[&<>"']/g, c => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  })[c]);
  const safeURL = value => {
    if (!/^https?:\/\//i.test(value) || /[\u0000-\u0020\u007f]/.test(value)) return null;
    try {
      const url = new URL(value);
      return ['http:', 'https:'].includes(url.protocol) && url.hostname ? url.href : null;
    } catch { return null; }
  };
  const aliases = {js: 'javascript', jsx: 'javascript', ts: 'typescript', tsx: 'typescript',
    py: 'python', rb: 'ruby', rs: 'rust', sh: 'bash', zsh: 'bash', shellscript: 'bash',
    'c++': 'cpp', cc: 'cpp', h: 'c', hpp: 'cpp', 'c#': 'csharp', cs: 'csharp',
    yml: 'yaml', html: 'xml', svg: 'xml', vue: 'xml', objc: 'objectivec',
    kt: 'kotlin', md: 'markdown', text: 'plaintext', txt: 'plaintext'};
  let tablePipe = '\ue000';

  // Marked extensions run before its built-in inline escape/emphasis rules. Code
  // spans, fences, indented code, and nested containers remain Marked's concern.
  function mathToken(src, previous = '') {
    const open = src.startsWith('\\[') ? '\\[' : src.startsWith('\\(') ? '\\('
      : src.startsWith('$$') ? '$$' : src.startsWith('$') ? '$' : null;
    if (!open) return;
    const display = open === '\\[' || open === '$$';
    const close = open === '\\[' ? '\\]' : open === '\\(' ? '\\)' : open;
    if (open === '$' && (/[\p{L}\p{N}_$]/u.test(previous) || !src[1] || /[\s$]/.test(src[1]))) return;
    let braces = 0;
    let unbalancedEnd = -1;
    const tokenAt = end => ({type: 'math', raw: src.slice(0, end + close.length),
      text: src.slice(open.length, end).split(tablePipe).join('|'), display});
    for (let i = open.length; i < src.length; i++) {
      if (!display && src[i] === '\n') break;
      // A price must not consume a dollar inside a later Markdown code span.
      if (open === '$' && src[i] === '`') break;
      if (src.startsWith(close, i)) {
        const validEnd = open !== '$' || (!/\s/.test(src[i - 1]) && !/[\d$]/.test(src[i + 1] || ''));
        if (braces === 0) return validEnd ? tokenAt(i) : undefined;
        if (validEnd && unbalancedEnd < 0) unbalancedEnd = i;
      }
      if (src[i] === '\\') { i++; continue; }
      if (src[i] === '{') braces++;
      if (src[i] === '}') braces = Math.max(0, braces - 1);
    }
    if (unbalancedEnd >= 0) return tokenAt(unbalancedEnd);
    // Keep unfinished backslash delimiters visible during incomplete responses.
    if (open[0] === '\\') return {type: 'mathLiteral', raw: open};
  }

  function renderMath(token) {
    const raw = token.raw.split(tablePipe).join('|');
    if (token.text.length > 16384) return '<code class="math-error">' + escapeHTML(raw) + '</code>';
    try {
      const html = katex.renderToString(token.text, {
        displayMode: token.display, output: 'htmlAndMathml', trust: false,
        throwOnError: true, strict: 'ignore', maxExpand: 1000, maxSize: 20,
        macros: Object.create(null)
      });
      return '<span class="' + (token.display ? 'math-display' : 'math-inline') + '">' + html + '</span>';
    } catch {
      return '<code class="math-error" title="Could not render this equation">' + escapeHTML(raw) + '</code>';
    }
  }

  const inlineMath = {
    name: 'math', level: 'inline',
    start: src => src.search(/\$|\\[([]/),
    tokenizer(src, tokens) {
      const previous = tokens.length ? tokens[tokens.length - 1].raw.slice(-1) : '';
      return mathToken(src, previous);
    },
    renderer: renderMath
  };
  const literalMath = {name: 'mathLiteral', level: 'inline', renderer: token => escapeHTML(token.raw)};
  const blockMath = {
    name: 'mathBlock', level: 'block',
    start(src) {
      const match = /(?:^|\n) {0,3}(?:\$\$|\\\[)/.exec(src);
      return match ? match.index : undefined;
    },
    tokenizer(src) {
      const indent = /^ {0,3}(?=\$\$|\\\[)/.exec(src);
      if (!indent) return;
      const token = mathToken(src.slice(indent[0].length));
      if (!token || token.type !== 'math') return;
      const end = indent[0].length + token.raw.length;
      const tail = /^[ \t]*(?:\n|$)/.exec(src.slice(end));
      if (!tail) return;
      return {...token, type: 'mathBlock', raw: src.slice(0, end + tail[0].length)};
    },
    renderer: token => '<div class="math-block">' + renderMath(token) + '</div>\n'
  };

  // GFM splits table cells before inline lexing. Mask only math's pipes, using
  // Marked's inline tokens so identical text inside code spans stays untouched.
  const maskParser = new marked.Marked({extensions: [inlineMath, literalMath]});
  function maskMathPipes(token) {
    if (token.type === 'math') return token.raw.replace(/\|/g, tablePipe);
    if (!token.tokens || token.type === 'codespan' || token.type === 'html') return token.raw;
    let cursor = 0;
    let result = '';
    for (const child of token.tokens) {
      const index = token.raw.indexOf(child.raw, cursor);
      if (index < 0) return token.raw;
      result += token.raw.slice(cursor, index) + maskMathPipes(child);
      cursor = index + child.raw.length;
    }
    return result + token.raw.slice(cursor);
  }

  const markdown = new marked.Marked({
    gfm: true, breaks: false, async: false,
    extensions: [inlineMath, literalMath, blockMath],
    tokenizer: {
      table(src) {
        if (!/^[^\n]*\|[^\n]*\n {0,3}[|:\- \t]+(?:\n|$)/.test(src)) return false;
        const end = src.search(/\n[ \t]*\n/);
        const candidate = end < 0 ? src : src.slice(0, end);
        const lexer = new marked.Lexer(maskParser.defaults);
        const masked = candidate.split('\n').map(line => lexer.inlineTokens(line).map(maskMathPipes).join('')).join('\n');
        if (masked === candidate) return false;
        const token = marked.Tokenizer.prototype.table.call(this, masked + src.slice(candidate.length));
        if (!token) return false;
        token.raw = src.slice(0, token.raw.length);
        return token;
      }
    },
    renderer: {
      // Raw HTML is text before DOMPurify ever parses a document; even detached
      // document parsing cannot trigger an attacker-supplied image request.
      html: ({text}) => escapeHTML(text),
      image({text, href}) {
        const label = escapeHTML(text || 'Image');
        const url = safeURL(href);
        return '<span class="markdown-image">[Image: ' + (url
          ? '<a href="' + escapeHTML(url) + '" rel="noopener noreferrer">' + label + '</a>' : label) + ']</span>';
      },
      link({href, title, tokens}) {
        const label = this.parser.parseInline(tokens);
        const url = safeURL(href);
        return url ? '<a href="' + escapeHTML(url) + '" rel="noopener noreferrer"' +
          (title ? ' title="' + escapeHTML(title) + '"' : '') + '>' + label + '</a>' : label;
      },
      code({text, lang}) {
        const requested = (lang || '').trim().split(/\s+/)[0].toLowerCase();
        const language = aliases[requested] || requested || 'plaintext';
        const label = /^[a-z0-9_+#.-]{1,40}$/.test(language) ? language : 'plaintext';
        let html = escapeHTML(text);
        // ponytail: cap highlight work at 100 KB; large fences remain exact text.
        if (text.length <= 100000 && hljs.getLanguage(label)) {
          try { html = hljs.highlight(text, {language: label, ignoreIllegals: true}).value; } catch {}
        }
        return '<pre data-language="' + label + '"><code class="hljs language-' + label + '">' + html + '</code></pre>\n';
      }
    }
  });

  window.renderMarkdown = src => {
    const source = String(src ?? '');
    try {
      // Use an absent single UTF-16 character: masking keeps table source offsets exact.
      let sentinel = 0xe000;
      while (source.includes(String.fromCharCode(sentinel)) && sentinel < 0xf8ff) sentinel++;
      tablePipe = String.fromCharCode(sentinel);
      if (source.includes(tablePipe)) throw Error('No table sentinel available');
      const html = markdown.parse(source);
      return DOMPurify.sanitize(html, {
        USE_PROFILES: {html: true, mathMl: true, svg: true},
        ALLOW_DATA_ATTR: false, ADD_ATTR: ['data-language', 'encoding'],
        ADD_TAGS: ['semantics', 'annotation'],
        // These contain geometry/layout, not URLs. The strict URI rule otherwise
        // strips KaTeX's SVG paths and dimensions, making radicals disappear.
        ADD_URI_SAFE_ATTR: [
          'data-language', 'type', 'encoding',
          'width', 'height', 'viewbox', 'preserveaspectratio', 'd',
          'x1', 'x2', 'y1', 'y2', 'stroke-width',
          'accent', 'accentunder', 'columnalign', 'columnlines', 'columnspacing',
          'depth', 'display', 'displaystyle', 'fence', 'largeop', 'linebreak',
          'linethickness', 'lspace', 'mathbackground', 'mathcolor', 'mathsize',
          'mathvariant', 'maxsize', 'minsize', 'notation', 'rowlines',
          'rowspacing', 'rspace', 'scriptlevel', 'separator', 'stretchy',
          'valign', 'voffset'
        ],
        ALLOWED_URI_REGEXP: /^https?:\/\//i,
        FORBID_TAGS: ['style', 'script', 'img', 'picture', 'source', 'iframe', 'object', 'embed',
          'video', 'audio', 'form', 'textarea', 'select', 'button', 'link', 'meta', 'base', 'foreignObject'],
        FORBID_ATTR: ['src', 'srcset', 'xlink:href', 'action', 'formaction', 'poster', 'background', 'id', 'name'],
        RETURN_TRUSTED_TYPE: false
      });
    } catch {
      return '<pre class="render-fallback">' + escapeHTML(source) + '</pre>';
    }
  };
})();
