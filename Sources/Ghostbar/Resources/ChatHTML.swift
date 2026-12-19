import Foundation

func jsonString(_ arr: [String]) -> String {
    (try? String(data: JSONSerialization.data(withJSONObject: arr), encoding: .utf8)) ?? "[]"
}

func chatHTML() -> String { return """
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
*,*::before,*::after{box-sizing:border-box;margin:0;padding:0}
:root{
  --bg:rgba(28,30,36,0.55);--surface:rgba(41,44,51,0.7);--border:rgba(255,255,255,0.08);
  --text:#d1d1d6;--muted:#a1a1b1;--accent:#4ade80;
  --user:#7dd3fc;--error:#f87171;--rec:#f87171;
  --font:'JetBrains Mono','Menlo',monospace;
}
html,body{height:100%;background:transparent;color:var(--text);
  font-family:var(--font);font-size:12.5px;line-height:1.6;
  overflow:hidden;-webkit-font-smoothing:antialiased}
#app{position:relative;background:var(--bg);border-radius:12px;display:flex;flex-direction:column;height:100vh;overflow:hidden}
#header{display:flex;align-items:center;justify-content:space-between;
  padding:9px 14px;border-bottom:1px solid var(--border);
  background:var(--surface);-webkit-app-region:drag;
  user-select:none;-webkit-user-select:none;cursor:default;flex-shrink:0}
#header *{user-select:none;-webkit-user-select:none}
#dot{width:6px;height:6px;border-radius:50%;background:var(--accent);
  box-shadow:0 0 5px var(--accent);animation:pulse 2.5s ease-in-out infinite;
  pointer-events:none}
@keyframes pulse{0%,100%{opacity:1}50%{opacity:.35}}
#header-left{display:flex;align-items:center;gap:8px;min-width:0}
#header-actions{display:flex;align-items:center;gap:4px;flex-shrink:0;-webkit-app-region:no-drag}
#backend-badge{font-size:9px;letter-spacing:.06em;text-transform:uppercase;
  color:var(--muted);padding:1px 5px;border:1px solid var(--border);border-radius:3px;
  pointer-events:none}
#autoscroll-btn{-webkit-appearance:none;appearance:none;background:none;
  border:1px solid var(--border);color:var(--muted);
  font-family:var(--font);font-size:12px;padding:1px 6px;border-radius:3px;
  cursor:pointer;transition:all .15s;line-height:1.4}
#autoscroll-btn.on{border-color:var(--accent);color:var(--accent)}
#autoscroll-btn:hover{border-color:var(--text);color:var(--text)}
#pin-btn,#clear-chat-btn{background:none;border:1px solid var(--border);color:var(--text);
  font-family:var(--font);font-size:10px;padding:4px 7px;border-radius:4px;
  min-height:32px;cursor:pointer;-webkit-app-region:no-drag}
#pin-btn.on{color:var(--accent);border-color:var(--accent)}
#pin-btn:hover,#clear-chat-btn:hover{background:var(--border)}
#pin-btn:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
#model-wrap{position:relative;display:flex;align-items:center;gap:6px;min-width:0}
#model-btn{background:transparent;border:none;color:var(--muted);
  font-family:var(--font);font-size:11.5px;cursor:pointer;outline:none;
  -webkit-app-region:no-drag;padding:2px 6px;border-radius:3px;
  display:flex;align-items:center;gap:5px;transition:color .15s;min-width:0}
#model-btn:hover{color:var(--text)}
#model-name{color:var(--text);max-width:38vw;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
#model-dropdown{display:none;position:fixed;top:44px;left:14px;
  background:#292c33;border:1px solid var(--border);border-radius:6px;
  width:min(360px,calc(100vw - 24px));z-index:999;overflow:hidden;max-height:calc(100vh - 60px);
  box-shadow:0 8px 24px rgba(0,0,0,.15)}
#model-dropdown.open{display:flex;flex-direction:column}
#model-search{margin:8px;padding:8px;width:calc(100% - 16px);min-height:34px;
  background:#1c1e24;color:var(--text);border:1px solid var(--border);border-radius:4px;
  font:12px var(--font);outline:none;flex-shrink:0}
#model-search:focus{border-color:var(--accent)}
#model-status{padding:0 10px 7px;font-size:10px;color:#a6a6b4;flex-shrink:0}
#model-results{overflow-y:auto;min-height:0;padding-bottom:4px}
.model-opt{display:block;width:100%;text-align:left;background:none;border:none;
  padding:8px 12px;min-height:32px;font-size:11.5px;cursor:pointer;color:var(--text);
  font-family:var(--font);transition:background .1s;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.model-opt:hover{background:var(--border)}
.model-opt.active{color:var(--accent)}
.model-opt.focused{background:rgba(74,222,128,.12);outline:1px solid var(--accent);outline-offset:-1px}
#msgs{flex:1;overflow-y:auto;padding:14px;scroll-behavior:smooth}
#msgs::-webkit-scrollbar{width:3px}
#msgs::-webkit-scrollbar-thumb{background:var(--border);border-radius:2px}
.msg{position:relative;margin-bottom:16px;animation:fadein .15s ease;background:var(--surface);padding:12px;border-radius:8px;border:1px solid var(--border);transition:all 0.3s;}
.msg.user{background:transparent;border-color:transparent;padding:4px 0px;}
@keyframes fadein{from{opacity:0;transform:translateY(3px)}to{opacity:1;transform:none}}
.lbl{font-size:10px;letter-spacing:.07em;text-transform:uppercase;margin-bottom:3px;color:var(--muted)}
.msg.user .lbl{color:var(--user)}
.msg.ai .lbl{color:var(--accent)}
.msg.err .lbl{color:var(--error)}
.body{white-space:pre-wrap;word-break:break-word}
.body.rendered{white-space:normal;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;font-size:14px;line-height:1.65}
.body.rendered h1{font-size:1.15em;font-weight:600;margin:10px 0 4px;color:#e5e5ea}
.body.rendered h2{font-size:1.05em;font-weight:600;margin:8px 0 3px;color:#e5e5ea}
.body.rendered h3{font-size:1em;font-weight:600;margin:6px 0 3px;color:#e5e5ea}
.body.rendered pre{background:rgba(0,0,0,.35);border-radius:6px;padding:10px 12px;
  overflow-x:auto;margin:8px 0;white-space:pre;border:1px solid var(--border);position:relative}
.code-tools{display:flex;align-items:center;gap:8px;white-space:normal;margin-bottom:10px;font:11px var(--font);color:var(--muted)}
.code-tools span{flex:1}
.code-copy-btn{background:none;border:1px solid var(--border);color:var(--text);
  padding:4px 8px;border-radius:4px;min-height:32px;cursor:pointer;font:11px var(--font)}
.code-copy-btn:hover{color:var(--accent);border-color:var(--accent)}
.body.rendered code{background:rgba(0,0,0,.3);border-radius:3px;padding:1px 5px;font-family:var(--font);font-size:.92em}
.body.rendered pre code{background:none;padding:0;font-size:.9em}
.body.rendered ul,.body.rendered ol{padding-left:18px;margin:4px 0}
.body.rendered li{margin:2px 0}
.body.rendered strong{color:#e5e5ea;font-weight:600}
.body.rendered em{font-style:italic;color:#c8c8d0}
.body.rendered hr{border:none;border-top:1px solid var(--border);margin:10px 0}
.body.rendered del{text-decoration:line-through;color:var(--muted)}
.body.rendered a{color:var(--accent);text-decoration:none}
.body.rendered a:hover{text-decoration:underline}
.sources{margin-top:10px;padding-top:8px;border-top:1px solid var(--border);font-size:11px}
.sources ol{padding-left:18px;margin-top:4px}
.sources a{color:var(--user);overflow-wrap:anywhere;text-decoration:underline}
.sources a:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
.msg.user .body{color:var(--user)}
.msg.err .body{color:var(--error)}
.cursor::after{content:'▋';color:var(--accent);animation:blink .65s step-end infinite;margin-left:1px}
@keyframes blink{0%,100%{opacity:1}50%{opacity:0}}
.copy-btn{position:absolute;top:8px;right:8px;background:none;
  border:1px solid var(--border);color:var(--muted);
  padding:3px 5px;border-radius:3px;line-height:0;
  cursor:pointer;opacity:0;transition:opacity .15s, color .1s, border-color .1s}
.msg:hover .copy-btn,.copy-btn:focus-visible{opacity:1}
.copy-btn:hover{color:var(--accent);border-color:var(--accent)}
.retry-btn{display:inline-block;margin-top:8px;background:none;
  border:1px solid var(--error);color:var(--error);
  font-family:var(--font);font-size:11px;padding:3px 10px;border-radius:3px;
  cursor:pointer;transition:all .15s}
.retry-btn:hover{background:var(--error);color:#1a1a1a}
#bottom{border-top:1px solid var(--border);background:var(--surface);
  padding:9px 14px;display:flex;align-items:flex-end;gap:6px;flex-shrink:0;flex-wrap:wrap}
#inp{flex:1;background:transparent;border:none;color:var(--text);
  font-family:var(--font);font-size:12.5px;outline:none;resize:none;
  line-height:1.5;min-width:120px;max-height:160px;overflow-y:auto;caret-color:var(--accent);tab-size:4}
#inp::placeholder{color:var(--muted)}
.action-btn{background:none;border:1px solid var(--border);color:var(--muted);
  font-family:var(--font);font-size:13px;padding:3px 8px;border-radius:4px;
  cursor:pointer;transition:all .15s;flex-shrink:0;margin-bottom:1px;line-height:1;min-height:32px;min-width:32px}
.action-btn:hover{border-color:var(--accent);color:var(--accent)}
button:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
button:disabled{opacity:.5;cursor:default}
#web-btn{min-height:32px;font-size:11px;color:var(--text)}
#web-btn.on{border-color:var(--accent);color:var(--accent);background:rgba(74,222,128,.09)}
#web-btn:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
#web-btn:disabled{opacity:.5;cursor:default}
#mic-btn{font-size:14px;padding:3px 7px}
#mic-btn.recording{border-color:var(--rec);color:var(--rec);animation:recpulse 1s ease-in-out infinite}
#mic-btn.transcribing{border-color:var(--muted);color:var(--muted);cursor:default}
@keyframes recpulse{0%,100%{box-shadow:0 0 0 0 rgba(248,113,113,.4)}50%{box-shadow:0 0 0 4px rgba(248,113,113,0)}}
#btn.stopping{border-color:var(--error);color:var(--error)}
#screenshot-btn{padding:5px 8px;line-height:0;font-size:13px}
#screenshot-btn.captured{border-color:var(--accent);color:var(--accent)}
#capture-permission{display:none;padding:8px 14px;color:var(--text);font-size:11px}
#capture-permission button{margin-top:6px;min-height:32px;color:var(--text)}
#capture-permission button:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
#attachments{display:flex;gap:6px;overflow-x:auto;padding:8px 14px;flex-shrink:0;max-height:96px}
#attachments:empty{display:none}
.attachment{display:flex;align-items:center;gap:8px;border:1px solid var(--border);background:var(--surface);
  border-radius:6px;padding:6px;min-width:150px;max-width:240px;font-size:11px}
.attachment img{width:40px;height:40px;object-fit:contain;border-radius:3px;background:#1c1e24}
.attachment-info{min-width:0;flex:1}.attachment-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.attachment-size{font-size:10px;color:var(--muted)}
.attachment button{background:none;color:var(--text);border:0;min-width:32px;min-height:32px;cursor:pointer}
.sent-attachments{display:flex;flex-wrap:wrap;gap:6px;margin-top:6px;white-space:normal;color:var(--text)}
#attachment-status,#attachment-error{font-size:11px;padding:0 14px 6px;flex-shrink:0}
#attachment-status:empty,#attachment-error:empty{display:none}
#attachment-error{color:var(--error)}
#drop-overlay{display:none;position:absolute;inset:6px;z-index:1000;border:2px dashed var(--accent);border-radius:10px;
  background:rgba(20,28,25,.95);align-items:center;justify-content:center;pointer-events:none;color:var(--accent);font-size:15px}
#app.dragging #drop-overlay{display:flex}
@media(max-width:520px){#inp{flex-basis:100%}#header{padding:8px}#backend-badge{display:none}#model-name{max-width:34vw}}
@media(prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important;scroll-behavior:auto!important}}
#hint{font-size:10px;color:var(--muted);padding:4px 14px 0;display:none;letter-spacing:.03em}
#hint.visible{display:block}
#close-btn{-webkit-appearance:none;appearance:none;background:none;border:none;
  color:var(--muted);font-size:16px;line-height:1;
  cursor:pointer;padding:0 4px;transition:color .15s;-webkit-app-region:no-drag}
#close-btn:hover{color:var(--error)}
#settings-btn{-webkit-appearance:none;appearance:none;background:none;border:none;
  color:var(--muted);line-height:0;padding:0 4px;cursor:pointer;
  transition:color .15s,transform .3s;-webkit-app-region:no-drag}
#settings-btn:hover{color:var(--text);transform:rotate(45deg)}
</style>
\(richContentHead())
\(chatUIStyles())
</head>
<body>
\(chatLayoutHTML())
<script>
let model = '', busy = false, currentBody = null;
let screenshotPrompt = null;
function setScreenshotPrompt(p) { screenshotPrompt = p; }
let micState = 'idle', streaming = false;
let autoScroll = true;
let pendingAttachments = [], attachmentMetadata = new Map(), attachmentImporting = false;
let webSearch = false, webSearchAvailable = false, lastWebSearch = false;
let messages = [];
const CTX_WINDOW = 20;
let lastUserText = '';
let lastRequestModel = '';
let lastAttachments = [];
let _messagesLenBeforeLastUser = 0;
let streamStartTime = 0, tokenCount = 0;
let streamRenderTimer = null;

function setSavedModel(m) {
  window.savedModel = m;
  if (m) { model = m; updateModelLabel(); }
  window.refreshUI?.();
}

let alwaysOnTop = true;
function setAlwaysOnTopState(enabled) {
  alwaysOnTop = enabled;
  const pin = document.getElementById('pin-btn');
  pin.classList.toggle('on', enabled);
  pin.setAttribute('aria-pressed', String(enabled));
  pin.title = enabled ? 'Keep on top: on' : 'Keep on top: off';
}
document.getElementById('pin-btn').addEventListener('click', () => {
  setAlwaysOnTopState(!alwaysOnTop);
  window.webkit.messageHandlers.setAlwaysOnTop.postMessage(alwaysOnTop);
});

window.webkit.messageHandlers.loadModels.postMessage({});
window.webkit.messageHandlers.checkWhisper.postMessage({});
window.webkit.messageHandlers.initModel.postMessage({});

// ── Copy icon SVGs ────────────────────────────────────────────────────────────
const COPY_ICON = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>';
const CHECK_ICON = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>';
const SEND_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5m-6 6 6-6 6 6"/></svg>';
const STOP_ICON = '<svg viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>';
const LOADING_ICON = '<svg class="loading-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M20 12a8 8 0 1 1-8-8"/></svg>';

// ── Code copy buttons ─────────────────────────────────────────────────────────
function addCodeCopyButtons(container) {
  container.querySelectorAll('pre').forEach(pre => {
    const code = pre.querySelector('code');
    if (!code || pre.querySelector('.code-copy-btn')) return;
    const tools = document.createElement('div');
    tools.className = 'code-tools';
    const language = document.createElement('span');
    language.textContent = pre.dataset.language || 'text';
    const cb = document.createElement('button');
    cb.className = 'code-copy-btn';
    cb.textContent = 'Copy code';
    cb.setAttribute('aria-label', 'Copy ' + language.textContent + ' code');
    cb.addEventListener('click', e => {
      e.stopPropagation();
      copyText(code.textContent, cb, 'Copy code');
    });
    const wrap = document.createElement('button'); wrap.className = 'code-wrap-btn';
    wrap.textContent = 'Wrap'; wrap.setAttribute('aria-pressed', 'false');
    wrap.addEventListener('click', () => {
      pre.classList.toggle('wrap'); wrap.setAttribute('aria-pressed', String(pre.classList.contains('wrap')));
    });
    tools.append(language, wrap, cb);
    pre.prepend(tools);
  });
}

let copyPending = null;
function onCopyResult(success) {
  if (!copyPending) return;
  const {button, label, timer} = copyPending;
  clearTimeout(timer); copyPending = null;
  button.disabled = false;
  button.textContent = success ? 'Copied' : 'Copy failed';
  setTimeout(() => { button.textContent = label; }, 1500);
}
function copyText(text, button, label) {
  if (copyPending) return;
  button.disabled = true;
  copyPending = {button, label, timer: setTimeout(() => onCopyResult(false), 3000)};
  if (window.webkit.messageHandlers.copyText) window.webkit.messageHandlers.copyText.postMessage(text);
  else navigator.clipboard.writeText(text).then(() => onCopyResult(true), () => onCopyResult(false));
}

function clearChat() {
  window.cancelQuickCapture?.();
  window.webkit.messageHandlers.clearChat.postMessage({});
  clearTimeout(streamRenderTimer); streamRenderTimer = null;
  if (copyPending) clearTimeout(copyPending.timer);
  copyPending = null;
  busy = false; streaming = false; currentBody = null;
  messages = []; lastUserText = ''; lastRequestModel = ''; lastAttachments = [];
  lastWebSearch = false; _messagesLenBeforeLastUser = 0; streamStartTime = 0; tokenCount = 0;
  pendingAttachments = []; attachmentMetadata.clear();
  document.getElementById('msgs').replaceChildren();
  renderAttachments(); setAttachmentImporting(false);
  document.getElementById('attachment-error').textContent = '';
  document.getElementById('attachment-status').textContent = '';
  document.getElementById('capture-permission').style.display = 'none';
  dragDepth = 0; _scArmed = false; _scCapArmed = false;
  onTranscription(null);
  const inp = document.getElementById('inp'); inp.value = ''; inp.style.height = 'auto';
  btn.innerHTML = SEND_ICON; btn.classList.remove('stopping'); btn.setAttribute('aria-label', 'Send message');
  closeModelPicker(); inp.focus();
  window.resetUIConversation?.();
}
document.getElementById('clear-chat-btn').addEventListener('click', () => requestClearChat());

// ── Model dropdown ────────────────────────────────────────────────────────────
const modelBtn      = document.getElementById('model-btn');
const modelName     = document.getElementById('model-name');
const modelDropdown = document.getElementById('model-dropdown');
const backendBadge  = document.getElementById('backend-badge');
const modelSearch   = document.getElementById('model-search');
const modelResults  = document.getElementById('model-results');
const modelStatus   = document.getElementById('model-status');
let availableModels = [], filteredModels = [], activeModelIndex = -1;
let modelLoadError = '', loadingModels = true;

function updateModelLabel() {
  modelName.textContent = model || (loadingModels ? 'loading…' : 'Choose model');
  modelBtn.title = model;
}
function closeModelPicker(restoreFocus = false) {
  modelDropdown.classList.remove('open');
  modelBtn.setAttribute('aria-expanded', 'false');
  if (restoreFocus) modelBtn.focus();
}
function positionModelPicker() {
  const rect = modelBtn.getBoundingClientRect();
  const below = innerHeight - rect.bottom - 20, above = rect.top - 20;
  const opensUp = above > below;
  modelDropdown.style.maxHeight = Math.min(400, Math.max(80, opensUp ? above : below)) + 'px';
  modelDropdown.style.top = Math.max(12, opensUp ? rect.top - modelDropdown.offsetHeight - 8 : rect.bottom + 8) + 'px';
  modelDropdown.style.left = Math.max(8, Math.min(rect.left, window.innerWidth - modelDropdown.offsetWidth - 8)) + 'px';
}
function highlightModel(index) {
  activeModelIndex = filteredModels.length ? Math.max(0, Math.min(index, filteredModels.length - 1)) : -1;
  modelResults.querySelectorAll('.model-opt').forEach((el, i) => el.classList.toggle('focused', i === activeModelIndex));
  const active = modelResults.children[activeModelIndex];
  if (active) {
    modelSearch.setAttribute('aria-activedescendant', active.id);
    active.scrollIntoView({block:'nearest'});
  } else modelSearch.removeAttribute('aria-activedescendant');
}
function chooseModel(id) {
  if (busy || !availableModels.includes(id)) return;
  model = id; window.savedModel = id;
  updateModelLabel();
  window.webkit.messageHandlers.saveModel.postMessage(id);
  updateWebButton();
  closeModelPicker(); document.getElementById('inp').focus();
}
function renderModelOptions() {
  const terms = modelSearch.value.trim().toLowerCase().split(/\\s+/).filter(Boolean);
  filteredModels = availableModels.filter(id => terms.every(term => id.toLowerCase().includes(term)));
  modelResults.replaceChildren();
  const fragment = document.createDocumentFragment();
  filteredModels.forEach((id, i) => {
    const option = document.createElement('button');
    option.type = 'button'; option.tabIndex = -1; option.id = 'model-option-' + i;
    option.className = 'model-opt' + (id === model ? ' active' : '');
    option.setAttribute('role', 'option'); option.setAttribute('aria-selected', String(id === model));
    option.textContent = id; option.title = id;
    option.addEventListener('click', () => chooseModel(id));
    fragment.appendChild(option);
  });
  modelResults.appendChild(fragment);
  modelStatus.textContent = loadingModels ? 'Loading models…' : modelLoadError ||
    (!filteredModels.length ? 'No matching models' :
      (model && !availableModels.includes(model) ? 'Saved model unavailable. Choose another.' :
        filteredModels.length + ' of ' + availableModels.length + ' models'));
  highlightModel(Math.max(0, filteredModels.indexOf(model)));
}
modelBtn.addEventListener('click', e => {
  e.stopPropagation();
  if (modelDropdown.classList.contains('open')) { closeModelPicker(); return; }
  modelDropdown.classList.add('open'); modelBtn.setAttribute('aria-expanded', 'true');
  window.closeViewMenu?.();
  modelSearch.value = ''; renderModelOptions(); positionModelPicker(); modelSearch.focus();
});
modelDropdown.addEventListener('click', e => e.stopPropagation());
document.addEventListener('click', () => closeModelPicker());
window.addEventListener('resize', () => { if (modelDropdown.classList.contains('open')) positionModelPicker(); });
modelSearch.addEventListener('input', renderModelOptions);
modelSearch.addEventListener('keydown', e => {
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault(); e.stopPropagation(); highlightModel(activeModelIndex + (e.key === 'ArrowDown' ? 1 : -1));
  } else if (e.key === 'Enter') {
    e.preventDefault(); e.stopPropagation();
    if (activeModelIndex >= 0) chooseModel(filteredModels[activeModelIndex]);
  } else if (e.key === 'Escape') {
    e.preventDefault(); e.stopPropagation(); closeModelPicker(true);
  }
});
modelDropdown.addEventListener('focusout', e => { if (!modelDropdown.contains(e.relatedTarget)) closeModelPicker(); });

document.getElementById('close-btn').addEventListener('click', () => {
  window.webkit.messageHandlers.closeWindow.postMessage({});
});
document.getElementById('settings-btn').addEventListener('click', () => {
  window.webkit.messageHandlers.openSettings.postMessage({});
});

const webBtn = document.getElementById('web-btn');
function updateWebButton() {
  const capturing = window.isQuickCapturePending?.() || false;
  webBtn.disabled = busy || attachmentImporting || capturing || !webSearchAvailable;
  modelBtn.disabled = busy || attachmentImporting || capturing;
  document.getElementById('btn').disabled = (attachmentImporting || capturing) && !streaming;
  document.getElementById('attach-btn').disabled = attachmentImporting || capturing;
  document.getElementById('screenshot-btn').disabled = attachmentImporting || capturing;
  webBtn.classList.toggle('on', webSearch);
  webBtn.setAttribute('aria-pressed', String(webSearch));
  webBtn.title = webSearchAvailable
    ? (webSearch ? 'Search the web: on' : 'Search the web: off') + ' · DuckDuckGo + direct page retrieval, no search API key'
    : 'Web search is loading';
  window.refreshUI?.();
}
function setWebSearchAvailable(available) {
  webSearchAvailable = available;
  if (!available) webSearch = false;
  updateWebButton();
}
webBtn.addEventListener('click', () => {
  webSearch = !webSearch;
  updateWebButton();
});
document.getElementById('msgs').addEventListener('click', e => {
  const link = e.target.closest('a');
  if (!link) return;
  e.preventDefault();
  if (link.protocol === 'https:' || link.protocol === 'http:') {
    window.webkit.messageHandlers.openSource.postMessage(link.href);
  }
});

function receiveSources(sources) {
  if (!currentBody || !sources.length) return;
  const panel = document.createElement('div');
  panel.className = 'sources';
  const label = document.createElement('strong');
  label.textContent = 'Sources';
  panel.appendChild(label);
  const list = document.createElement('ol');
  for (const source of sources) {
    let url;
    try { url = new URL(source.url); } catch (_) { continue; }
    if (!['https:', 'http:'].includes(url.protocol)) continue;
    const row = document.createElement('li'), link = document.createElement('a');
    link.href = url.href;
    link.textContent = source.title || url.hostname;
    link.rel = 'noopener noreferrer';
    row.appendChild(link); list.appendChild(row);
  }
  if (!list.childElementCount) return;
  panel.appendChild(list);
  currentBody.closest('.msg').appendChild(panel);
}

// ── Auto-scroll toggle ────────────────────────────────────────────────────────
const autoscrollBtn = document.getElementById('autoscroll-btn');
autoscrollBtn.classList.toggle('on', autoScroll);

autoscrollBtn.addEventListener('click', e => {
  e.stopPropagation();
  autoScroll = !autoScroll;
  autoscrollBtn.classList.toggle('on', autoScroll);
  autoscrollBtn.title = autoScroll ? 'Auto-scroll: on' : 'Auto-scroll: off';
  if (autoScroll) {
    const msgs = document.getElementById('msgs');
    msgs.scrollTop = msgs.scrollHeight;
  }
  window.refreshUI?.();
});

document.getElementById('msgs').addEventListener('scroll', () => {
  const msgs = document.getElementById('msgs');
  const atBottom = msgs.scrollHeight - msgs.scrollTop - msgs.clientHeight < 40;
  if (!atBottom && streaming) {
    autoScroll = false;
    autoscrollBtn.classList.remove('on');
  }
});

function modelsLoading() {
  loadingModels = true; availableModels = []; modelLoadError = '';
  renderModelOptions();
}
function receiveModels(models, backend, saved = window.savedModel || '', error = '') {
  backendBadge.textContent = backend;
  loadingModels = false; modelLoadError = error;
  availableModels = [...new Set(models.filter(id => typeof id === 'string' && id.length))];
  if (saved) { model = saved; window.savedModel = saved; }
  else if (!model && availableModels.length) model = availableModels[0];
  updateModelLabel(); renderModelOptions();
  updateWebButton();
}

// ── Whisper ───────────────────────────────────────────────────────────────────
function onWhisperStatus(hasBin, hasModel) {
  const hint = document.getElementById('hint');
  if (!hasBin) { hint.textContent = 'Voice needs whisper.cpp. Set it up in Settings when you need it.'; }
  else if (!hasModel) { hint.textContent = 'Voice needs a Whisper model. Set it up in Settings when you need it.'; }
  micBtn.disabled = !hasBin || !hasModel;
  micBtn.dataset.unavailableReason = micBtn.disabled ? hint.textContent : '';
  if (micBtn.disabled) micBtn.title = hint.textContent;
}

// ── Mic ───────────────────────────────────────────────────────────────────────
const micBtn = document.getElementById('mic-btn');
const btn    = document.getElementById('btn');
const MIC_ICON = micBtn.innerHTML;
btn.innerHTML = SEND_ICON;

function shortcutLabel() {
  let s = '';
  if (shortcut.ctrl)  s += '⌃';
  if (shortcut.opt)   s += '⌥';
  if (shortcut.shift) s += '⇧';
  if (shortcut.cmd)   s += '⌘';
  s += shortcut.key.toUpperCase();
  return s || '—';
}

function toggleMic() {
  if (micBtn.disabled) { window.showToast?.(micBtn.title); return; }
  if (micState === 'idle') {
    micState = 'recording';
    micBtn.classList.add('recording');
    micBtn.title = 'Stop (' + shortcutLabel() + ')';
    window.webkit.messageHandlers.startRecording.postMessage({});
  } else if (micState === 'recording') {
    micBtn.classList.remove('recording');
    micBtn.title = 'Record (' + shortcutLabel() + ')';
    window.webkit.messageHandlers.stopRecording.postMessage({});
  }
}

micBtn.addEventListener('click', e => { e.preventDefault(); toggleMic(); });

let shortcut = {cmd:true, opt:true, ctrl:false, shift:false, key:''};
function setShortcut(s) { shortcut = s; }
let captureShortcut = {cmd:true, opt:true, ctrl:false, shift:false, key:'c'};
function setCaptureShortcut(s) { captureShortcut = s; }

const MOD_KEYS = new Set(['Meta','Alt','Control','Shift']);
let _scArmed = false, _scCapArmed = false;
function resetShortcutArming() { _scArmed = false; _scCapArmed = false; }
window.addEventListener('blur', resetShortcutArming);
document.addEventListener('visibilitychange', resetShortcutArming);

function triggerCapture() {
  if (!screenshotBtn.disabled) {
    window.closeViewMenu?.();
    screenshotBtn.innerHTML = LOADING_ICON;
    screenshotBtn.disabled = true;
    window.webkit.messageHandlers.captureScreen.postMessage({});
  }
}

document.addEventListener('keydown', e => {
  if (captureShortcut.key &&
      e.metaKey===captureShortcut.cmd && e.altKey===captureShortcut.opt &&
      e.ctrlKey===captureShortcut.ctrl && e.shiftKey===captureShortcut.shift &&
      (e.key.toLowerCase()===captureShortcut.key ||
       e.code.toLowerCase()==='key'+captureShortcut.key)) {
    e.preventDefault(); _scArmed = false; _scCapArmed = false;
    triggerCapture(); return;
  }
  if (shortcut.key) {
    if (e.metaKey===shortcut.cmd && e.altKey===shortcut.opt &&
        e.ctrlKey===shortcut.ctrl && e.shiftKey===shortcut.shift &&
        (e.key.toLowerCase()===shortcut.key ||
         e.code.toLowerCase()==='key'+shortcut.key)) {
      e.preventDefault(); toggleMic();
    }
    return;
  }
  const micMatch = e.metaKey===shortcut.cmd && e.altKey===shortcut.opt &&
                   e.ctrlKey===shortcut.ctrl && e.shiftKey===shortcut.shift;
  const capMatch = e.metaKey===captureShortcut.cmd && e.altKey===captureShortcut.opt &&
                   e.ctrlKey===captureShortcut.ctrl && e.shiftKey===captureShortcut.shift;
  if (MOD_KEYS.has(e.key)) {
    if (!shortcut.key)        _scArmed    = micMatch;
    if (!captureShortcut.key) _scCapArmed = capMatch;
  } else {
    _scArmed = false; _scCapArmed = false;
  }
});

document.addEventListener('keyup', e => {
  if (!MOD_KEYS.has(e.key)) return;
  if (_scArmed)    { _scArmed = false;    toggleMic(); }
  if (_scCapArmed) { _scCapArmed = false; triggerCapture(); }
});

btn.addEventListener('click', e => {
  e.preventDefault();
  if (streaming) {
    window.webkit.messageHandlers.stopStream.postMessage({});
    streaming = false; busy = false;
    updateWebButton();
    if (currentBody) {
      const raw = currentBody.dataset.raw || '';
      currentBody.classList.remove('cursor');
      flushStreamRender();
      if (raw) {
        messages.push({role: 'assistant', content: raw});
      } else {
        messages.length = _messagesLenBeforeLastUser;
      }
      showStreamStats();
    }
    currentBody = null;
    btn.innerHTML = SEND_ICON; btn.classList.remove('stopping');
    btn.setAttribute('aria-label', 'Send message');
    window.refreshUI?.();
    return;
  }
  send();
});

function onRecordingStarted() { micState = 'recording'; }

function onTranscribing() {
  micState = 'transcribing';
  micBtn.classList.remove('recording');
  micBtn.classList.add('transcribing');
  micBtn.innerHTML = LOADING_ICON;
}

function onTranscription(text) {
  micState = 'idle';
  micBtn.classList.remove('recording','transcribing');
  micBtn.innerHTML = MIC_ICON;
  micBtn.title = micBtn.dataset.unavailableReason || 'Record (' + shortcutLabel() + ')';
  if (text && text.trim()) {
    const inp = document.getElementById('inp');
    inp.value = text.trim();
    inp.style.height = 'auto';
    inp.style.height = Math.min(inp.scrollHeight, 160) + 'px';
    inp.focus();
  }
}

function onMicError(msg) {
  micState = 'idle';
  micBtn.classList.remove('recording','transcribing');
  micBtn.innerHTML = MIC_ICON;
  micBtn.title = micBtn.dataset.unavailableReason || 'Record (' + shortcutLabel() + ')';
  addMsg('err').textContent = msg;
}

// ── Chat ──────────────────────────────────────────────────────────────────────
function addMsg(role, requestModel = model) {
  const c = document.getElementById('msgs'), d = document.createElement('div');
  d.className = 'msg ' + role;
  const L = {user:'you', ai:requestModel, err:'error'};
  d.innerHTML = '<div class="lbl"></div><div class="body"></div>';
  d.querySelector('.lbl').textContent = L[role] || role;
  if (role === 'ai') {
    const copyBtn = document.createElement('button');
    copyBtn.className = 'copy-btn';
    copyBtn.title = 'Copy';
    copyBtn.setAttribute('aria-label', 'Copy response as Markdown');
    copyBtn.innerHTML = COPY_ICON;
    copyBtn.addEventListener('click', () => {
      const body = d.querySelector('.body');
      const text = body.getAttribute('data-raw') || body.textContent;
      copyText(text, copyBtn, 'Copy');
    });
    d.appendChild(copyBtn);
  }
  c.appendChild(d);
  window.refreshUI?.();
  c.scrollTop = c.scrollHeight;
  return d.querySelector('.body');
}

function appendToken(t) {
  if (!currentBody || !t) return;
  tokenCount++;
  currentBody.dataset.raw = (currentBody.dataset.raw || '') + t;
  if (tokenCount === 1) return flushStreamRender();
  // Coalesce bursts and leave more time for Markdown as the answer grows.
  if (streamRenderTimer === null) {
    const length = currentBody.dataset.raw.length;
    streamRenderTimer = setTimeout(flushStreamRender, length < 1200 ? 24 : length < 5000 ? 50 : 100);
  }
}

function flushStreamRender() {
  clearTimeout(streamRenderTimer); streamRenderTimer = null;
  if (!currentBody) return;
  const selection = window.getSelection();
  if (streaming && selection && !selection.isCollapsed && currentBody.contains(selection.anchorNode)) {
    streamRenderTimer = setTimeout(flushStreamRender, 150); return;
  }
  const codeState = Array.from(currentBody.querySelectorAll('pre')).map(pre => ({wrap:pre.classList.contains('wrap'), scroll:pre.scrollLeft}));
  const readingPosition = document.getElementById('msgs').scrollTop;
  currentBody.innerHTML = renderMarkdown(currentBody.dataset.raw || '');
  currentBody.classList.add('rendered');
  addCodeCopyButtons(currentBody);
  currentBody.querySelectorAll('pre').forEach((pre, index) => {
    if (codeState[index]?.wrap) { pre.classList.add('wrap'); pre.querySelector('.code-wrap-btn')?.setAttribute('aria-pressed','true'); }
    if (codeState[index]) pre.scrollLeft = codeState[index].scroll;
  });
  if (autoScroll) {
    const msgs = document.getElementById('msgs');
    msgs.scrollTop = msgs.scrollHeight;
  } else document.getElementById('msgs').scrollTop = readingPosition;
  window.refreshUI?.();
}

function showStreamStats() {
  if (!currentBody || !streamStartTime) return;
  const elapsed = (Date.now() - streamStartTime) / 1000;
  if (elapsed < 0.1 || tokenCount < 2) return;
  const lbl = currentBody.closest('.msg') && currentBody.closest('.msg').querySelector('.lbl');
  if (lbl) lbl.textContent = lbl.textContent.split('·')[0].trim() + ' · ' + elapsed.toFixed(1) + ' s';
}

function endStream(isError) {
  streaming = false; busy = false;
  updateWebButton();
  btn.innerHTML = SEND_ICON; btn.classList.remove('stopping');
  btn.setAttribute('aria-label', 'Send message');
  if (!currentBody) return;
  const raw = currentBody.dataset.raw || '';
  currentBody.classList.remove('cursor');
  flushStreamRender();
  if (raw) {
    if (!isError) messages.push({role: 'assistant', content: raw});
  } else {
    messages.length = _messagesLenBeforeLastUser;
  }
  showStreamStats();
  if (isError || !raw) {
    const msgDiv = currentBody.closest('.msg');
    const retryBtn = document.createElement('button');
    retryBtn.className = 'retry-btn';
    retryBtn.textContent = '↺ retry';
    const retryText = lastUserText, retryAttachments = lastAttachments.slice(), retrySearch = lastWebSearch;
    const retryHistory = messages.slice(0, _messagesLenBeforeLastUser), retryModel = lastRequestModel;
    retryBtn.addEventListener('click', () => {
      if (busy || attachmentImporting || window.isQuickCapturePending?.()) return;
      if (typeof editingMessage !== 'undefined' && editingMessage) { showToast('Finish or cancel your edit first.'); return; }
      if (!availableModels.includes(retryModel)) {
        addMsg('err').textContent = 'The original model is unavailable. Choose a model and send again.';
        return;
      }
      messages = retryHistory.slice();
      if (msgDiv) msgDiv.remove();
      sendText(retryText, retryAttachments, retrySearch, retryModel);
    });
    if (msgDiv) msgDiv.appendChild(retryBtn);
  }
  currentBody = null;
  window.refreshUI?.();
  if (window.updateFind && !document.getElementById('find-bar').hidden) updateFind();
}

// ── Screenshot ────────────────────────────────────────────────────────────────
const screenshotBtn = document.getElementById('screenshot-btn');
const SCREENSHOT_ICON = screenshotBtn.innerHTML;
document.getElementById('capture-settings-btn').addEventListener('click', () => {
  window.webkit.messageHandlers.openCaptureSettings.postMessage({});
});

screenshotBtn.addEventListener('click', e => {
  e.preventDefault();
  triggerCapture();
});

document.getElementById('attach-btn').addEventListener('click', () => {
  window.webkit.messageHandlers.pickAttachments.postMessage({});
});

function setAttachmentImporting(importing) {
  attachmentImporting = importing;
  if (importing) document.getElementById('attachment-error').textContent = '';
  document.getElementById('app').classList.remove('dragging');
  document.getElementById('attachment-status').textContent = importing
    ? (window.isQuickCapturePending?.() ? 'Capturing and sending…' : 'Preparing attachments…') : '';
  screenshotBtn.innerHTML = SCREENSHOT_ICON;
  updateWebButton();
  if (!importing) window.finishQuickCapture?.();
}

function attachmentChip(file, removable) {
  const chip = document.createElement('div');
  chip.className = 'attachment'; chip.title = file.name;
  if (file.kind === 'image') {
    const preview = document.createElement('button'); preview.className = 'preview-button';
    preview.setAttribute('aria-label', 'Preview ' + file.name);
    if (typeof file.preview === 'string' && file.preview.startsWith('data:image/png;base64,')) {
      const image = document.createElement('img'); image.src = file.preview; image.alt = file.name; preview.appendChild(image);
    } else preview.innerHTML = SCREENSHOT_ICON;
    preview.addEventListener('click', () => previewAttachment(file)); chip.appendChild(preview);
  }
  const info = document.createElement('div'), name = document.createElement('div'), size = document.createElement('div');
  info.className = 'attachment-info'; name.className = 'attachment-name'; size.className = 'attachment-size';
  name.textContent = file.name;
  size.textContent = (file.size < 1048576 ? Math.max(1, Math.round(file.size / 1024)) + ' KB' : (file.size / 1048576).toFixed(1) + ' MB') +
    (file.kind === 'text' ? ' · text content' : ' · ' + file.kind);
  info.append(name, size); chip.appendChild(info);
  if (removable) {
    const remove = document.createElement('button'); remove.textContent = '×';
    remove.setAttribute('aria-label', 'Remove ' + file.name);
    remove.addEventListener('click', () => {
      pendingAttachments = pendingAttachments.filter(id => id !== file.id);
      attachmentMetadata.delete(file.id);
      window.webkit.messageHandlers.removeAttachment.postMessage(file.id);
      renderAttachments();
    });
    chip.appendChild(remove);
  }
  return chip;
}

function renderAttachments() {
  document.getElementById('attachments').replaceChildren(...pendingAttachments.map(id => attachmentChip(attachmentMetadata.get(id), true)));
}

function receiveAttachments(files) {
  for (const file of files) {
    if (!file || typeof file.id !== 'string' || typeof file.name !== 'string' || attachmentMetadata.has(file.id)) continue;
    if (pendingAttachments.length >= 16) {
      window.webkit.messageHandlers.removeAttachment.postMessage(file.id);
      onAttachmentError('Attach at most 16 files per message.');
      continue;
    }
    attachmentMetadata.set(file.id, file); pendingAttachments.push(file.id);
  }
  document.getElementById('capture-permission').style.display = 'none';
  screenshotBtn.innerHTML = SCREENSHOT_ICON;
  renderAttachments();
}

function onAttachmentError(message) {
  document.getElementById('app').classList.remove('dragging');
  document.getElementById('attachment-error').textContent = message;
}

let dragDepth = 0;
document.addEventListener('dragenter', e => {
  if (e.dataTransfer && Array.from(e.dataTransfer.types).includes('Files')) {
    e.preventDefault(); dragDepth++;
    document.getElementById('app').classList.add('dragging');
  }
});
document.addEventListener('dragleave', () => {
  if (--dragDepth <= 0) { dragDepth = 0; document.getElementById('app').classList.remove('dragging'); }
});
document.addEventListener('drop', () => { dragDepth = 0; document.getElementById('app').classList.remove('dragging'); }, true);
document.addEventListener('dragend', () => { dragDepth = 0; document.getElementById('app').classList.remove('dragging'); });

function onScreenshotError(permissionRequired = false) {
  screenshotBtn.innerHTML = SCREENSHOT_ICON;
  screenshotBtn.disabled = false;
  screenshotBtn.title = 'Screen capture failed — check System Settings > Privacy > Screen Recording';
  document.getElementById('capture-permission').style.display = permissionRequired ? 'block' : 'none';
  if (!permissionRequired) addMsg('err').textContent = 'Screen capture failed. Try again on a visible desktop window.';
}

function webSearchFinished() {
  if (!streaming || !currentBody) return;
  const label = currentBody.closest('.msg').querySelector('.lbl');
  label.textContent = label.textContent.replace(' · searching web…', ' · answering with web sources');
}

function sendText(text, files = pendingAttachments.slice(), search = webSearch, requestModel = model) {
  if (busy || attachmentImporting || window.isQuickCapturePending?.() || !text) return;
  if (!Array.isArray(files)) files = [];
  if (files.length > 16) { onAttachmentError('Attach at most 16 files per message.'); return; }
  if (!availableModels.includes(requestModel)) {
    addMsg('err').textContent = 'Choose an available model before sending.';
    return;
  }
  closeModelPicker();
  if (window.closeFind) closeFind();
  const userMessage = {role:'user', content:text, attachments:files.slice()};
  const userBody = addMsg('user'); userBody.textContent = text;
  const userNode = userBody.closest('.msg');
  const edit = document.createElement('button'); edit.className = 'edit-btn'; edit.textContent = 'Edit';
  edit.title = 'Edit and resend this message'; edit.setAttribute('aria-label', edit.title);
  edit.addEventListener('click', () => beginEdit(userMessage, userNode)); userNode.querySelector('.lbl').appendChild(edit);
  if (files.length) {
    const attached = document.createElement('div'); attached.className = 'sent-attachments';
    files.forEach(id => {
      const file = attachmentMetadata.get(id);
      if (file) attached.appendChild(attachmentChip(file, false));
    });
    userBody.appendChild(attached);
  }
  currentBody = addMsg('ai', requestModel);
  currentBody.dataset.raw = '';
  currentBody.innerHTML = '<span class="thinking" role="status" aria-label="Thinking"><i></i><i></i><i></i></span>';
  currentBody.classList.add('cursor');
  busy = true; streaming = true;
  updateWebButton();
  if (search) currentBody.closest('.msg').querySelector('.lbl').textContent += ' · searching web…';
  streamStartTime = Date.now(); tokenCount = 0;
  btn.innerHTML = STOP_ICON; btn.classList.add('stopping');
  btn.setAttribute('aria-label', 'Stop response');
  lastUserText = text;
  lastRequestModel = requestModel;
  lastAttachments = files.slice();
  lastWebSearch = search;
  _messagesLenBeforeLastUser = messages.length;
  messages.push(userMessage);
  pendingAttachments = pendingAttachments.filter(id => !files.includes(id)); renderAttachments();
  document.getElementById('attachment-error').textContent = '';
  document.getElementById('attachment-status').textContent = '';
  let ctx = messages.length > CTX_WINDOW ? messages.slice(-CTX_WINDOW) : messages;
  if (ctx[0]?.role === 'assistant') ctx = ctx.slice(1);
  window.webkit.messageHandlers.sendMessage.postMessage({messages: ctx, model: requestModel, webSearch: search});
}

function send() {
  if (busy || attachmentImporting || window.isQuickCapturePending?.()) return;
  if (typeof editingMessage !== 'undefined' && editingMessage) { submitEdit(); return; }
  const inp = document.getElementById('inp');
  let text = inp.value.trim();
  if (!text && webSearch && pendingAttachments.length) {
    onAttachmentError('Type a search question when Web is on, or turn Web off to read attachments without searching.');
    return;
  }
  if (!text && pendingAttachments.length) text = pendingAttachments.every(id => attachmentMetadata.get(id).kind === 'image')
    ? screenshotPrompt || 'Read the attached images and help with their contents.'
    : 'Read the attached files and help with their contents.';
  if (!text) return;
  if (!availableModels.includes(model)) {
    addMsg('err').textContent = 'Choose an available model before sending.';
    return;
  }
  inp.value = ''; inp.style.height = 'auto';
  sendText(text);
}

document.getElementById('inp').addEventListener('keydown', e => {
  const command = typeof uiSettings !== 'undefined' && uiSettings.sendWithCommand;
  if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && (!command || e.metaKey)) { e.preventDefault(); send(); }
});
document.getElementById('inp').addEventListener('input', e => {
  e.target.style.height = 'auto'; e.target.style.height = Math.min(e.target.scrollHeight, 160) + 'px';
});

</script>
\(chatUIScript())
</body>
</html>
""" }
