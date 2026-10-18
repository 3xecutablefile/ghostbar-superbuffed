// JavaScript; chat-ui.js; native WKWebView layout, preferences and local chat interactions.
let uiSettings = {textScale: 1, appearance: 'system', sendWithCommand: false};
let editingMessage = null, findMatches = [], findIndex = -1, toastTimer = null;
const uiDialog = document.getElementById('ui-dialog');
const viewMenu = document.getElementById('view-menu');
const emptyState = document.getElementById('empty-template').content.firstElementChild.cloneNode(true);
const input = document.getElementById('inp');
let dialogReturnFocus = null;
let quickCaptureRequest = null, quickCaptureSequence = 0;

function setGlobalShortcutStatus(status) {
  if (!status || typeof status.shortcut !== 'string' || typeof status.mode !== 'string') return;
  const label = document.getElementById('global-shortcut-status');
  label.textContent = status.shortcut + ' · ' + status.mode;
  label.title = typeof status.detail === 'string' ? status.detail : '';
}

function isQuickCapturePending() { return quickCaptureRequest !== null; }
function discardQuickCaptureFiles(files) {
  for (const file of files || []) {
    if (typeof file?.id === 'string' && !attachmentMetadata.has(file.id))
      window.webkit.messageHandlers.removeAttachment.postMessage(file.id);
  }
}
function cancelQuickCapture() {
  const previous = quickCaptureRequest; quickCaptureRequest = null;
  discardQuickCaptureFiles(previous?.files);
  updateWebButton();
}
function requestQuickCapture() {
  if (busy || attachmentImporting || editingMessage || quickCaptureRequest) return;
  if (!availableModels.includes(model)) { showToast('Choose an available model first.'); return; }
  quickCaptureRequest = {
    id: 'quick-' + Date.now() + '-' + (++quickCaptureSequence), model, search: webSearch,
    prompt: screenshotPrompt?.trim() || 'Read the attached screenshot and help with its contents.', files: null
  };
  closeViewMenu(); closeModelPicker();
  document.getElementById('attachment-error').textContent = '';
  document.getElementById('attachment-status').textContent = 'Capturing and sending…';
  updateWebButton();
  window.webkit.messageHandlers.quickCapture.postMessage({requestID: quickCaptureRequest.id});
}
function onQuickCaptureReady(files, requestID) {
  if (!quickCaptureRequest || quickCaptureRequest.id !== requestID) { discardQuickCaptureFiles(files); return; }
  if (!Array.isArray(files) || files.length !== 1 || files[0]?.kind !== 'image' || typeof files[0].id !== 'string') {
    discardQuickCaptureFiles(Array.isArray(files) ? files : []);
    onQuickCaptureError('Quickcapture did not return a screenshot. Try again.', requestID, false); return;
  }
  quickCaptureRequest.files = files;
  finishQuickCapture();
}
function onQuickCaptureError(message, requestID, permissionRequired = false) {
  if (!quickCaptureRequest || quickCaptureRequest.id !== requestID) return;
  cancelQuickCapture();
  document.getElementById('attachment-status').textContent = '';
  document.getElementById('capture-permission').style.display = permissionRequired ? 'block' : 'none';
  onAttachmentError(message || 'Quickcapture failed. Try again.');
}
function finishQuickCapture() {
  const request = quickCaptureRequest;
  if (!request?.files || attachmentImporting) return;
  if (busy || editingMessage || !availableModels.includes(request.model)) {
    onQuickCaptureError('The chat or selected model changed. Try Quickcapture again.', request.id); return;
  }
  // Clear the request before send: repeated completion callbacks cannot send twice.
  quickCaptureRequest = null;
  const file = request.files[0]; attachmentMetadata.set(file.id, file);
  document.getElementById('capture-permission').style.display = 'none';
  sendText(request.prompt, [file.id], request.search, request.model);
  updateWebButton();
}
document.getElementById('quick-capture-btn').addEventListener('click', requestQuickCapture);

function showToast(text) {
  clearTimeout(toastTimer);
  document.getElementById('toast').textContent = text;
  toastTimer = setTimeout(() => { document.getElementById('toast').textContent = ''; }, 3000);
}
function setUISettings(settings) {
  if (settings && typeof settings.textScale === 'number' && Number.isFinite(settings.textScale))
    uiSettings.textScale = Math.max(.85, Math.min(2, settings.textScale));
  if (['system','light','dark'].includes(settings?.appearance)) uiSettings.appearance = settings.appearance;
  if (typeof settings?.sendWithCommand === 'boolean') uiSettings.sendWithCommand = settings.sendWithCommand;
  document.documentElement.dataset.appearance = uiSettings.appearance;
  document.documentElement.style.setProperty('--text-scale', uiSettings.textScale);
  document.getElementById('text-scale').value = uiSettings.textScale;
  document.getElementById('text-scale-value').textContent = Math.round(uiSettings.textScale * 100) + '%';
  document.getElementById('command-send').checked = uiSettings.sendWithCommand;
  document.getElementById('send-hint').textContent = uiSettings.sendWithCommand
    ? '⌘Return to send · Return for a new line' : 'Return to send · Shift Return for a new line';
  document.querySelectorAll('[data-appearance-choice]').forEach(button => {
    button.setAttribute('aria-pressed', String(button.dataset.appearanceChoice === uiSettings.appearance));
  });
  resizeComposer();
}
function saveUISetting(key, value) {
  setUISettings({...uiSettings, [key]: value});
  window.webkit.messageHandlers.saveUISettings?.postMessage(uiSettings);
}
function setSystemAccessibility(settings) {
  document.documentElement.dataset.reduceTransparency = String(!!settings.reducedTransparency);
  document.documentElement.dataset.increaseContrast = String(!!settings.increasedContrast);
  document.documentElement.dataset.reducedMotion = String(!!settings.reducedMotion);
}
function resizeComposer() {
  input.placeholder = 'Message…';
  input.style.height = 'auto';
  input.style.height = Math.min(input.scrollHeight, Math.min(160, Math.max(30, innerHeight * .24))) + 'px';
}
function refreshUI() {
  if (typeof uiSettings === 'undefined') return;
  const empty = !document.querySelector('#msgs .msg');
  document.getElementById('app').classList.toggle('is-empty', empty);
  if (empty && !emptyState.isConnected) document.getElementById('msgs').appendChild(emptyState);
  if (!empty) emptyState.remove();
  document.querySelectorAll('.edit-btn').forEach(button => { button.disabled = busy || attachmentImporting || isQuickCapturePending(); });
  const quick = document.getElementById('quick-capture-btn');
  quick.disabled = busy || attachmentImporting || !!editingMessage || isQuickCapturePending() || !availableModels.includes(model);
  quick.setAttribute('aria-busy', String(isQuickCapturePending()));
  const distance = msgs.scrollHeight - msgs.scrollTop - msgs.clientHeight;
  document.getElementById('jump-latest').hidden = empty || distance < 60;
  autoscrollBtn.setAttribute('aria-pressed', String(autoScroll));
  autoscrollBtn.classList.toggle('on', autoScroll);
  document.getElementById('btn').title = streaming ? 'Stop response · ⌘.' : editingMessage ? 'Send edited message' : 'Send message';
}
function closeViewMenu(restore = false) {
  viewMenu.hidden = true;
  document.getElementById('view-options-btn').setAttribute('aria-expanded', 'false');
  if (restore) document.getElementById('view-options-btn').focus();
}
function positionViewMenu() {
  const rect = document.getElementById('view-options-btn').getBoundingClientRect();
  viewMenu.style.left = Math.max(12, Math.min(innerWidth - viewMenu.offsetWidth - 12, rect.right - viewMenu.offsetWidth)) + 'px';
  viewMenu.style.top = Math.min(rect.bottom + 8, innerHeight - viewMenu.offsetHeight - 12) + 'px';
}
document.getElementById('view-options-btn').addEventListener('click', event => {
  event.stopPropagation();
  closeModelPicker();
  if (!viewMenu.hidden) { closeViewMenu(true); return; }
  viewMenu.hidden = false; positionViewMenu();
  event.currentTarget.setAttribute('aria-expanded', 'true');
  document.getElementById('text-scale').focus();
});
viewMenu.addEventListener('click', event => event.stopPropagation());
viewMenu.addEventListener('focusout', event => {
  if (event.relatedTarget && !viewMenu.contains(event.relatedTarget) && event.relatedTarget.id !== 'view-options-btn') closeViewMenu();
});
document.addEventListener('click', () => closeViewMenu());
document.getElementById('text-scale').addEventListener('input', event => saveUISetting('textScale', Number(event.target.value)));
document.getElementById('reset-text-size').addEventListener('click', () => saveUISetting('textScale', 1));
document.getElementById('command-send').addEventListener('change', event => saveUISetting('sendWithCommand', event.target.checked));
document.querySelectorAll('[data-appearance-choice]').forEach(button => button.addEventListener('click', () => saveUISetting('appearance', button.dataset.appearanceChoice)));

function openDialog(title, description, content, actions = []) {
  if (uiDialog.open) uiDialog.close();
  dialogReturnFocus = document.activeElement;
  closeViewMenu(); closeModelPicker();
  uiDialog.replaceChildren(); uiDialog.removeAttribute('data-kind');
  const heading = document.createElement('h2'); heading.id = 'ui-dialog-title'; heading.className = 'dialog-title'; heading.textContent = title;
  const detail = document.createElement('p'); detail.className = 'dialog-description'; detail.textContent = description;
  uiDialog.append(heading, detail);
  if (content) uiDialog.appendChild(content);
  const footer = document.createElement('div'); footer.className = 'dialog-actions';
  for (const action of actions) {
    const button = document.createElement('button'); button.textContent = action.label;
    if (action.id) button.id = action.id;
    if (action.className) button.className = action.className;
    button.addEventListener('click', () => { if (action.run) dialogReturnFocus = input; uiDialog.close(); action.run?.(); });
    footer.appendChild(button);
  }
  if (!actions.length) {
    const close = document.createElement('button'); close.textContent = 'Done'; close.addEventListener('click', () => uiDialog.close()); footer.appendChild(close);
  }
  uiDialog.appendChild(footer); uiDialog.showModal();
  footer.querySelector('button')?.focus();
}
uiDialog.addEventListener('close', () => {
  if (!uiDialog.open && dialogReturnFocus?.isConnected) dialogReturnFocus.focus();
});
function requestClearChat() {
  if (!messages.length && !input.value && !pendingAttachments.length && !busy && !attachmentImporting && micState === 'idle') { clearChat(); return; }
  openDialog('Start a new chat?', 'This clears the conversation, draft, and attachments, and stops the current response or recording. This session is not saved.', null, [
    {label:'Keep chatting', id:'dialog-cancel'},
    {label:'Clear and start', id:'dialog-confirm', className:'destructive', run:clearChat}
  ]);
}
function beginEdit(message, node) {
  if (busy || attachmentImporting || isQuickCapturePending()) { showToast('Wait for the current response or import to finish.'); return; }
  if (!messages.includes(message)) { showToast('This message is no longer in the active conversation.'); return; }
  if (editingMessage) cancelEdit();
  editingMessage = {message, node, draft:input.value, draftFiles:pendingAttachments.slice()};
  pendingAttachments = []; renderAttachments();
  input.value = message.content;
  const count = message.attachments?.length || 0;
  document.querySelector('#edit-banner span').textContent = 'Edit & resend' + (count ? ' · keeps ' + count + ' original attachment' + (count === 1 ? '' : 's') : '') + ' · later replies will be replaced';
  document.getElementById('edit-banner').hidden = false;
  resizeComposer(); input.focus();
  refreshUI();
}
function cancelEdit() {
  if (!editingMessage) return;
  input.value = editingMessage.draft;
  pendingAttachments = [...new Set([...editingMessage.draftFiles, ...pendingAttachments])];
  editingMessage = null;
  document.getElementById('edit-banner').hidden = true;
  renderAttachments(); resizeComposer(); input.focus();
  refreshUI();
}
function resetUIConversation() {
  editingMessage = null;
  document.getElementById('edit-banner').hidden = true;
  document.getElementById('find-input').value = ''; closeFind();
  closeViewMenu(); refreshUI();
}
function submitEdit() {
  if (!editingMessage || busy || attachmentImporting) return;
  const original = editingMessage, index = messages.indexOf(original.message), text = input.value.trim();
  if (index < 0) { cancelEdit(); showToast('The conversation changed. Select the message again.'); return; }
  if (!text || !availableModels.includes(model)) { showToast('Enter a message and choose an available model.'); return; }
  const files = [...new Set([...(original.message.attachments || []), ...pendingAttachments])];
  if (files.length > 16) { onAttachmentError('Attach at most 16 files per message.'); return; }
  messages = messages.slice(0, index);
  let node = original.node;
  while (node) { const next = node.nextElementSibling; node.remove(); node = next; }
  editingMessage = null; document.getElementById('edit-banner').hidden = true;
  sendText(text, files);
  pendingAttachments = original.draftFiles;
  input.value = original.draft; renderAttachments(); resizeComposer();
}
document.getElementById('cancel-edit').addEventListener('click', cancelEdit);

function onAttachmentPreview(file) {
  if (!file || file.kind !== 'image' || typeof file.dataURL !== 'string' || !file.dataURL.startsWith('data:image/png;base64,')) return;
  const wrap = document.createElement('div'); wrap.id = 'preview-image-wrap';
  const image = document.createElement('img'); image.src = file.dataURL; image.alt = file.name; wrap.appendChild(image);
  openDialog(file.name, 'Image attached to this conversation.', wrap);
  uiDialog.dataset.kind = 'preview';
}
function previewAttachment(file) {
  window.webkit.messageHandlers.previewAttachment?.postMessage(file.id);
}

function clearFindMarks() {
  document.querySelectorAll('#msgs mark.find-match').forEach(mark => { const parent = mark.parentNode; mark.replaceWith(...mark.childNodes); parent.normalize(); });
  findMatches = []; findIndex = -1;
}
function updateFind() {
  clearFindMarks();
  const query = document.getElementById('find-input').value.trim().toLowerCase();
  if (query) {
    const nodes = [], walker = document.createTreeWalker(msgs, NodeFilter.SHOW_TEXT, {
      acceptNode: node => node.parentElement.closest('.body') && !node.parentElement.closest('.katex,button,.code-tools')
        ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT
    });
    while (walker.nextNode()) nodes.push(walker.currentNode);
    for (const node of nodes) {
      const value = node.textContent, lower = value.toLowerCase();
      let start = 0, match = lower.indexOf(query), fragment = document.createDocumentFragment();
      if (match < 0) continue;
      while (match >= 0 && findMatches.length < 200) {
        fragment.append(value.slice(start, match));
        const mark = document.createElement('mark'); mark.className = 'find-match'; mark.textContent = value.slice(match, match + query.length);
        fragment.appendChild(mark); findMatches.push(mark); start = match + query.length; match = lower.indexOf(query, start);
      }
      fragment.append(value.slice(start)); node.replaceWith(fragment);
      if (findMatches.length >= 200) break;
    }
  }
  selectFind(0, false);
}
function selectFind(index, scroll = true) {
  findIndex = findMatches.length ? (index + findMatches.length) % findMatches.length : -1;
  findMatches.forEach((mark, i) => mark.classList.toggle('current', i === findIndex));
  document.getElementById('find-count').textContent = findMatches.length ? (findIndex + 1) + ' / ' + findMatches.length + (findMatches.length === 200 ? '+' : '') : 'No matches';
  document.getElementById('find-prev').disabled = document.getElementById('find-next').disabled = !findMatches.length;
  if (scroll && findIndex >= 0) { autoScroll = false; findMatches[findIndex].scrollIntoView({block:'center'}); refreshUI(); }
}
function openFind() {
  closeViewMenu(); document.getElementById('find-bar').hidden = false;
  document.getElementById('find-input').focus(); document.getElementById('find-input').select(); updateFind();
}
function closeFind() {
  clearFindMarks(); document.getElementById('find-bar').hidden = true;
}
document.getElementById('find-input').addEventListener('input', updateFind);
document.getElementById('find-input').addEventListener('keydown', event => {
  if (event.key === 'Enter') { event.preventDefault(); selectFind(findIndex + (event.shiftKey ? -1 : 1)); }
});
document.getElementById('find-next').addEventListener('click', () => selectFind(findIndex + 1));
document.getElementById('find-prev').addEventListener('click', () => selectFind(findIndex - 1));
document.getElementById('find-close').addEventListener('click', () => { closeFind(); input.focus(); });
document.getElementById('find-chat-btn').addEventListener('click', openFind);
function showShortcutHelp() {
  const content = document.createElement('div'); content.id = 'shortcut-help';
  const table = document.createElement('table');
  for (const [label, keys] of [['New chat','⌘N'],['Find in chat','⌘F'],['Attach files','⌘O'],['Stop response','⌘.'],['Text size','⌘+ / ⌘− / ⌘0'],['Provider settings','⌘,'],['Hide window','⌘W / Esc'],['Show shortcuts','⌘/'],['Send message',uiSettings.sendWithCommand ? '⌘Return' : 'Return'],['New line',uiSettings.sendWithCommand ? 'Return' : 'Shift Return']]) {
    const row = table.insertRow(); row.insertCell().textContent = label;
    const key = document.createElement('kbd'); key.textContent = keys; row.insertCell().appendChild(key);
  }
  content.appendChild(table);
  openDialog('At your fingertips', 'These shortcuts work while Ghostbar has keyboard focus. The global show/hide shortcut stays configurable in Settings.', content);
}
document.getElementById('shortcuts-btn').addEventListener('click', showShortcutHelp);

const msgs = document.getElementById('msgs');
msgs.addEventListener('scroll', refreshUI, {passive:true});
document.getElementById('jump-latest').addEventListener('click', () => {
  autoScroll = true; msgs.scrollTop = msgs.scrollHeight; refreshUI();
});
document.getElementById('header').addEventListener('mousedown', event => {
  if (event.button === 0 && !event.target.closest('button,input,a,select,textarea'))
    window.webkit.messageHandlers.dragWindow?.postMessage({});
});
document.addEventListener('keydown', event => {
  if (event.isComposing) return;
  if (event.key === 'Escape') {
    if (uiDialog.open) return;
    if (!viewMenu.hidden) closeViewMenu(true);
    else if (modelDropdown.classList.contains('open')) closeModelPicker(true);
    else if (!document.getElementById('find-bar').hidden) { closeFind(); input.focus(); }
    else if (editingMessage) cancelEdit();
    else window.webkit.messageHandlers.closeWindow.postMessage({});
    event.preventDefault(); event.stopImmediatePropagation(); return;
  }
  if (!event.metaKey || event.altKey || event.ctrlKey || uiDialog.open) return;
  const key = event.key.toLowerCase();
  const actions = {
    n: requestClearChat, f: openFind, o: () => document.getElementById('attach-btn').click(),
    '.': () => { if (streaming) btn.click(); }, ',': () => document.getElementById('settings-btn').click(),
    w: () => window.webkit.messageHandlers.closeWindow.postMessage({}), '/': showShortcutHelp,
    '+': () => saveUISetting('textScale', Math.min(2, Math.round((uiSettings.textScale + .1) * 100) / 100)),
    '=': () => saveUISetting('textScale', Math.min(2, Math.round((uiSettings.textScale + .1) * 100) / 100)),
    '-': () => saveUISetting('textScale', Math.max(.85, Math.round((uiSettings.textScale - .1) * 100) / 100)),
    '0': () => saveUISetting('textScale', 1)
  };
  if (actions[key]) { event.preventDefault(); event.stopImmediatePropagation(); actions[key](); }
}, true);
input.addEventListener('input', resizeComposer);
window.addEventListener('resize', () => { resizeComposer(); if (!viewMenu.hidden) positionViewMenu(); refreshUI(); });
setUISettings(uiSettings); refreshUI();
