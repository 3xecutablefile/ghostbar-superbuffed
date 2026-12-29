# Ghostbar Superbuffed

A modified version of [rbc33/Ghostbar](https://github.com/rbc33/Ghostbar), with
independent web search, direct page retrieval, streaming answers, and clickable sources.
The original Swift/AppKit app and its Git history are retained.

Ghostbar Superbuffed is part of the modular **OpenSuite** macOS ecosystem, alongside
[OpenPad](https://github.com/3xecutablefile/Openpad). Shared optional settings live in
`~/.config/opensuite/config.json`. If that file is absent, Ghostbar keeps its existing
local configuration.

## What This Fork Adds

- **Web: on/off** beside the message box. On searches DuckDuckGo, fetches readable
  text from the top pages using Scrapling, and sends that evidence to your chosen chat model.
  Off makes an ordinary chat request. No hosted OpenAI/Azure search tool is used.
- **Automatic software updates** through Sparkle, with signed update feeds and
  downloads, a **Check for Updates…** menu command, an **Automatically Update** toggle,
  and an **Update Ready — Install & Relaunch** menu command once a background download is staged.
- A **Sources** list beneath searched answers, with links that open in your
  default browser. Markdown links in answers are clickable too.
- Streaming that preserves UTF-8 across network chunks, handles provider errors,
  and finishes on terminal provider events.
- Cancellation and retry handling that keeps the original search mode.
- A runnable regression check using the actual WKWebView.
- A **Pin: on/off** control in the chat header. On keeps Ghostbar above ordinary
  app windows using `NSWindow.Level.screenSaver + 100` (level 1100); off restores normal window stacking.
  Pinned chat also remains visible when its application receives **Hide Others**.
  The choice is saved across launches, and the default is on.
- **New chat** in the header confirms before clearing messages, drafts, and
  attachments. It stops the response/recording while keeping your model and settings.
- Opening chat from the hotkey or menu brings up a non-activating panel, leaving
  keyboard focus in your current app. Click Ghostbar to move keyboard input into
  the panel when you want to type. Opening Settings intentionally activates it.
- Searchable model pickers in both chat and Settings. Type a name, use arrows
  and Enter to choose, or Escape to close. Chat selections save immediately;
  Settings selections save with the form. Exact model IDs survive app/system
  restarts, including model variant suffixes.
- Rendered equations, syntax-highlighted code with **Copy code** buttons, tables,
  task lists, and nested Markdown. Formatting updates while answers stream.
- Screenshot and file attachments through **⌘V**, **drag-and-drop**, or the **+**
  button. Previews can be removed before sending; files stay with their original
  messages in follow-up requests and retries.
- A rebuilt **Liquid Glass layout** with a quiet header, readable conversation,
  floating composer, upward-opening model search, and adaptive light/dark appearance.
  Uses native Liquid Glass on macOS 26 when built with the macOS 26 SDK; older
  macOS/SDKs use native frosted material. Reduce Transparency uses an opaque surface.
- Minimal chrome: icon-only New chat/Pin/More controls, a compact composer, and
  neutral glass. Keyboard/session hints live in **More (•••)**.
  Window fades, menu entrances, message/attachment arrivals, and button feedback
  use brief animations and respect macOS Reduce Motion.
- **System-wide dictation** and **cursor-context voice-to-action**. Local Whisper
  transcription can insert cleaned text into the focused app, or a spoken command
  can rewrite a selection, draft a reply, or answer in the stealth overlay. Details
  are in [docs/VoiceDictation.md](docs/VoiceDictation.md).
- **Notch hover line**, **Where's X? pointer**, and a **notch task list**. A thin
  white line hugs the MacBook notch, retracts when idle, and expands as the mouse
  approaches. Spatial questions draw a highlight box, pulse, and labeled arrow on the matching control.
  Tasks persist in `~/.config/opensuite/` and Application Support.
  **Hands mode** can control installed Mac apps through a multi-step screen loop.
  Details are in [docs/NotchUX.md](docs/NotchUX.md).
- **Capture** in the composer takes a screenshot and attaches it for review.
  **Quickcapture** captures and immediately sends the new screenshot with your
  configured screenshot prompt (or a general screenshot-reading prompt). It uses
  the selected model/Web setting and normal conversation context, preserves any
  unsent text/files, and never sends on capture failure. It is disabled during a
  response, import, or message edit. New chat cancels a pending Quickcapture.
- **View options** in the header: text scaling from 85–200%, Auto/Light/Dark
  appearance, send-with-Command-Return, follow-new-replies, find, and shortcut help.
  Display preferences persist. Increase Contrast and Reduce Motion are respected.
- **Edit** a sent prompt and resend it with its original attachments. Later replies
  are replaced; an unrelated unsent draft is restored afterward. Cancel preserves it.
- **Wrap** long code lines, **Jump to latest** without losing your reading position,
  and click an image thumbnail for a larger preview.

Web search works independently of the model provider. It needs no search API key
or separate Python installation.
Your model provider still receives the prompt and retrieved evidence, so its normal
inference charges apply. **Actual Scrapling 0.5.2** parses search results and extracts
page text. The app includes isolated Python/Scrapling runtimes for Apple Silicon and
Intel; it does not depend on system Python or install packages when you first search.

## Build and Run

Requirements: macOS 13 or later and Xcode Command Line Tools with Swift 5.9+.
The packaging script builds both Apple Silicon and Intel slices.
Build using Xcode 26 / the macOS 26 SDK for the native Liquid Glass shell.

```bash
git clone https://github.com/3xecutablefile/ghostbar-superbuffed.git
cd ghostbar-superbuffed
bash build.sh
open dist/Ghostbar-Superbuffed-v1.4.0-universal-adhoc.dmg
```

The script produces a universal DMG in `dist/`, along with `SHA256SUMS`, signing
metadata, and release notes. It verifies the signed app inside the mounted DMG.
To install, quit Ghostbar and drag the app from the DMG into Applications.
Local builds default to ad-hoc signing; macOS may require **Privacy & Security →
Open Anyway** on first launch. Existing release images are never overwritten.

The menu-bar hexagon opens chat and Settings. This fork retains Ghostbar's
`com.local.ghostbar` bundle ID and therefore shares existing Ghostbar preferences.
The upstream Homebrew cask and upstream releases do not contain this fork's changes.

## Automated Releases

### In-app automatic updates

Install an updater-enabled Ghostbar Superbuffed build once. Older builds cannot
update themselves because they do not contain the updater. After that, the app
checks the public stable-release feed every **6 hours**, downloads available
updates in the background, and keeps a staged update ready until you install it.
When a download is ready, the menu-bar icon shows a small badge and the menu
starts with **Update Ready (vX.Y.Z) — Install & Relaunch**, which installs the
staged update and relaunches immediately. Ghostbar still installs that update on
a normal quit if you leave it staged. Automatic downloads do not interrupt an
active chat. If an update needs your attention before it is downloaded, the menu
shows an update reminder. **Check for Updates…** opens the standard update
interface; **Automatically Update** enables/disables both scheduled checks and
automatic downloads, and your choice persists.

Both the feed and the downloaded archive are signed with Ed25519. Sparkle verifies
the archive before extraction. The app embeds only the **public verification key**;
the private signing key is held in the maintainer's Keychain and the repository's
`SPARKLE_PRIVATE_KEY` Actions secret, never in source or release files. No GitHub
token is needed by installed apps because the repository and releases are public.
Update requests do not include model credentials or chat data, and system profiling
is disabled.

The stable feed is published as the latest release's `appcast.xml`. Main-branch
builds generate, sign and verify it before publishing the release atomically.
Prereleases do not replace the stable feed. Bundle identity `com.local.ghostbar`
provides preference and upgrade compatibility across the project rename.

### Release pipeline

**Every push to any branch automatically builds and publishes a DMG release.**
No manual tags or version input are needed. GitHub creates the release tag for
the built commit. Default-branch builds are normal releases; other branches
produce prereleases. Branch deletions do not build.

Versions increment from the workflow run number (for example `1.4.8`, `1.4.9`),
with rollover to keep Apple's bundle version fields valid. You can also start a
new build through **Actions → Build and release DMG → Run workflow**:

```bash
gh workflow run release.yml
```

The workflow runs the regression check, builds both architectures on `macos-15`,
signs the app and DMG, verifies the packaged app, and publishes a GitHub release
with the DMG, checksum, and `build-info.json` attached directly to the release.
Stable releases additionally include the signed `appcast.xml` update feed. The
version sequence starts above the old 1.3.x local installers, so upgrades never
depend on a numerically lower release version.
This avoids consuming Actions artifact storage. The repository's visibility
controls access to its releases.

### Apple Signing and Notarization

With no Apple secrets configured, releases are named **`adhoc`**. Their signatures
verify integrity; they are not Developer ID signatures or Apple notarization.

For Developer ID signing and notarization, add all five repository Actions secrets:

| Secret | Value |
|---|---|
| `APPLE_CERTIFICATE_P12_BASE64` | Base64 of a password-protected Developer ID Application `.p12`, including its private key |
| `APPLE_CERTIFICATE_PASSWORD` | The `.p12` password |
| `APPLE_ID` | Apple account used for notarization |
| `APPLE_TEAM_ID` | Apple Developer team ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for that Apple account |

The workflow imports the certificate into a temporary keychain, enables hardened
runtime and secure timestamps, submits the signed DMG with `notarytool`, requires
an **Accepted** result, staples the ticket, and checks Gatekeeper before release.
Temporary certificate/keychain files are removed afterward. A partial setup fails
instead of silently falling back. Notarized artifacts are named **`notarized`**;
configure the secrets and push again to use that path.

Never place certificates, passwords, provider keys, or local configuration in Git.
Apple signing requires an Apple Developer membership and a valid Developer ID
Application certificate; the workflow cannot create those credentials.

Sparkle update signing is independent of Apple signing and works for ad-hoc releases
too. `config/sparkle-public-key.txt` contains the public key built into the app.
The corresponding private key must be available to main-branch release workflows
as `SPARKLE_PRIVATE_KEY`. On the maintainer's Mac, the existing Keychain account is
`com.local.ghostbar.superbuffed.updates`. Preserve this key across releases so
installed apps can authenticate future updates. Forks should generate their own
key and change the update-feed URL before distribution.

## Configure Your Provider

Open **menu-bar hexagon → Settings**, or the gear in the chat header.

### OpenCode models

Select **Providers → OpenCode**, refresh, and choose any model OpenCode makes
available. Ghostbar asks your installed OpenCode for its model list, so configured
providers, existing API-key connections and OAuth sign-ins are handled by OpenCode
itself. Ghostbar does not copy those credentials or hardcode provider/model lists.
Exact provider/model identities, nested model names and saved `#variant` suffixes
are preserved. OpenCode and custom providers keep separate saved model selections.
Use **Exact model** to enter a specific `provider/model#variant`, or leave it blank
to use the model picker. Config overrides such as `OPENCODE_CONFIG`,
`OPENCODE_CONFIG_DIR` and `OPENCODE_CONFIG_CONTENT` are applied consistently to
discovery and inference when present in the app's environment. Otherwise OpenCode
uses its normal global configuration and connections.

This integration requires the installed **OpenCode v2 API**. A fresh Ghostbar setup
prefers OpenCode when installed; existing custom provider settings remain selected
until you change them. OpenCode is found in `~/.opencode/bin`, Homebrew locations
or PATH. Discovery makes no inference calls; sending a chat uses the chosen
provider's normal account and billing.

Each response runs through a private, password-protected loopback OpenCode runtime.
Ghostbar verifies a deny-all tool permission rule before sending a prompt: models
answer chat questions but cannot run commands, modify files or invoke tools. The
temporary chat session is removed afterward; Stop and quitting terminate only
Ghostbar's own runtime. Existing OpenCode sessions are left alone. Incompatible
runtimes fail before inference rather than falling back to an unprotected session.

Conversation history is replayed as a role-labelled transcript. Text attachments
are included with their original messages; images/PDFs use native OpenCode file
attachments labelled by message number, with a **20 MB per-file** limit. Web mode
uses the same independent search and Scrapling evidence as custom providers.

### Custom endpoints

Select **Providers → Custom** for the existing provider types and your own URL,
API key and model. Keys entered here remain in macOS Keychain. Switching to
OpenCode does not delete or replace a saved custom key.

| Field | OpenAI | Azure OpenAI |
|---|---|---|
| Providers | `Custom` | `Custom` |
| Backend | `OpenAI` | `OpenAI` |
| URL | `https://api.openai.com/v1` | `https://YOUR-RESOURCE.openai.azure.com/openai/v1` |
| API key | Your own key | Your own resource key |
| Model | Any supported chat model | Your Chat Completions deployment |

Enter the base URL without `/responses` or `/chat/completions`. Click **Test**,
refresh the model list, select a model, and **Save**. Test checks model discovery;
send a message to verify inference. Refresh discovers models from `/models` (or
Ollama's `/api/tags`). Alternatively, enter an exact **Model ID** manually and Save;
manual IDs work even when an endpoint does not implement model discovery. The
manual ID takes precedence over the discovered model picker until you clear it.

Click **Web: off** to enable search, then send your question. Search starts off
when the chat page loads. You can also use the Anthropic, OpenRouter or Ollama
backend. If search fails, Ghostbar shows the error rather than silently sending
an ordinary, ungrounded request to the model.

### How Search Works

1. The latest user message (up to 500 characters) becomes a DuckDuckGo HTML search
   query. History, attachment bytes, system prompts and API keys are never sent to
   the search engine. Write a self-contained question for follow-up searches;
   Ghostbar does not rewrite queries using conversation history or extract search
   terms from screenshots/files.
2. Ghostbar extracts up to five unique public HTTP(S) result links and snippets.
3. It fetches the first three pages concurrently, extracting headings, paragraphs,
   lists and code with Scrapling while removing scripts, navigation, forms and hidden elements.
   Each page is capped at 2 MiB and 6,000 extracted characters. Requests use short
   timeouts and at most five redirects. Each connection is pinned to validated
   public IP addresses using macOS's built-in `/usr/bin/curl`, including after
   redirects, so a DNS change cannot redirect a validated hostname to your local
   network. Curl runs without a shell, user configuration or proxies. No page
   JavaScript runs, and the fetcher does not use browser cookies, saved logins or
   provider credentials. The downloaded HTML is passed to an isolated, bounded
   Scrapling helper for CSS/XPath extraction. This uses Scrapling's parser package;
   browser/stealth extras are not included.
4. Bounded evidence is appended to the current model request alongside the original
   conversation and attachments. The model is instructed to treat pages as untrusted
   data and cite the supplied URLs. The Sources list comes from actual retrieved
   search results, not URLs invented by the model.
5. The answer streams through the provider's normal chat API. Stop, New chat and a
   replacement request cancel retrieval and discard late results as well as cancelling
   an active answer stream. Retry repeats the same query/search mode with fresh results.

A page that cannot be fetched keeps its search snippet, explicitly marked as
snippet-only in the evidence. No results, search-engine errors and human checks
produce an error without a model call. DuckDuckGo can rate-limit automated requests;
Ghostbar does not bypass challenges. JavaScript-only, login-protected and non-text
pages are not fully readable. Search results have the search engine's freshness;
the retrieval timestamp is not a claim about when a page was updated.

## Voice and Screenshots

Voice transcription uses a separately installed whisper.cpp CLI and GGML model.
For compact English transcription:

```bash
brew install whisper.cpp
mkdir -p "$HOME/.ollama-chat"
curl -fL --retry 2 \
  'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin' \
  -o "$HOME/.ollama-chat/ggml-small.en-q5_1.bin"
```

This English-only model is about 190 MB. Ghostbar discovers it automatically if
another model is not already present in a higher-priority search directory.
Allow **Accessibility**, **Microphone**, and **Screen & System Audio Recording**. Ghostbar treats those three as required setup for voice, Hands, and screen highlights, and shows a live Required Permissions checklist on launch until all three are granted.
Transcription fills the input box; press Enter to send it.

Optional **system-wide dictation** and **voice-to-action** use the same local
Whisper pipeline. Enable them in **Settings → Voice**. Dictation inserts cleaned
text into the focused field of any app. Voice-to-action reads the current
selection and optional screen context, then rewrites, drafts, highlights a
control, updates the notch task list, or answers in the overlay. Both modes need
Microphone access; inserting or reading another app's text needs Accessibility.
They stay off until you enable them. **Hold Fn + Control** is the Ultron
trigger for Voice-to-Action: hold both keys for about 150 ms to talk, then
release. Ghostbar does not listen continuously in the background. While you
hold, a black Dynamic Island-style orb pill under the notch shows a pulsing
red glowing orb and live mic waveform. Releasing shows the Whisper transcript,
then morphs the orb into two thin counter-rotating rings with live status such
as **Finding on screen…**, **Opening Spotify…**, or **Prompting OpenCode…**.
Spoken replies pulse neural-synapse lines inside the orb, then a short
confirmation fades out after about 2.5 seconds. A single Fn press stays with
macOS, so it does not fight the input-source or emoji picker. Settings can
still choose single Fn, Control+Option+Command+V / D, or Off.
**Speak voice confirmations and answers** is on by default and uses the built-in
macOS voice. Say **prompt OpenCode to …** or
**ask OpenCode in \<folder\> to …** to open Terminal in that folder and send the
task to OpenCode. Notch hover, the task list, and Hands mode are described in
[docs/NotchUX.md](docs/NotchUX.md).

| Action | Default Shortcut |
|---|---|
| Show/hide chat | Control+Option+Command+G |
| Start/stop microphone, with chat focused | Press and release Command+Option |
| Capture screenshot, with chat focused | Press and release Command+Shift |
| System-wide dictation, when enabled | Control+Option+Command+D |
| Voice-to-action, when enabled | Control+Option+Command+V |
| Hold Fn + Control push-to-talk, when enabled | Hold Fn + Control, then release |
| Send / new line | Enter / Shift+Enter |
| New chat / find in chat | Command+N / Command+F |
| Attach files / stop response | Command+O / Command+. |
| Increase / decrease / reset text size | Command+Plus / Command+Minus / Command+0 |
| View keyboard shortcuts / provider settings | Command+/ / Command+, |
| Hide the chat window | Command+W or Escape |

Shortcut bindings are editable in Settings. Screenshots require a vision-capable
model. Screen-capture exclusion is inherited from upstream and depends on macOS
and the capture application; universal invisibility is not verified here.

The global show/hide shortcut uses macOS native hotkey registration, which does
not require Accessibility permission. The default **Control+Option+Command+G**
avoids common system shortcuts. Existing custom bindings remain saved; change
Show / Hide in Settings to use the new default.
The chat header shows the actual saved binding and its active input path. The
status menu reports when neither global input path is available, so a registration
conflict does not fail silently.

A `CGEventTap` on a dedicated thread takes priority when Accessibility access is
available, intercepting the shortcut before ordinary application handling. Native
registration is the permission-free fallback. Only one global route owns the
shortcut at a time, so delayed events cannot double-toggle chat.
**Enable Keyboard Tap…** in the menu opens **System Settings →
Privacy & Security → Accessibility** when needed; granting that permission is
optional for the native hotkey. Native registration follows the current keyboard
layout. Settings pauses global handling while you edit bindings. Microphone and
screenshot shortcuts remain chat-focused. OS-reserved combinations, another app's
registration, and protected input contexts can still limit global shortcut delivery.

The Carbon fallback installs its handler and registration at the event dispatcher,
following the approach in [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts/blob/main/Sources/KeyboardShortcuts/HotKey.swift).
Event interception uses Apple's [CGEvent tap API](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate(tap:place:options:eventsofinterest:callback:userinfo:)).
Successful registration alone is not proof of physical key delivery.

Pinned chat uses level 1100, Settings uses 1101, and the native model picker opens
above its parent, including during modal Settings. Chat briefly yields to the
native status menu while that menu is open, then returns to 1100. Raising the panel
does not activate Ghostbar or move keyboard focus from your current app. The global
shortcut leaves an open attachment sheet in place.

Pin also sets `NSWindow.canHide = false`, so ordinary application hiding cannot
remove the panel. Pin off restores normal application-hiding behavior. Ghostbar's
close button, Escape, Command+W, and show/hide shortcut still dismiss pinned chat.
This does not establish compatibility with OS-enforced assessment sessions.
The static [AssessPrep 12.2.0 inspection](docs/assessprep-static-analysis.md)
records the relevant mechanisms and the unverified behavior.

The new shortcuts apply while Ghostbar has keyboard focus. The native red close
button, Escape, and Command+W hide chat immediately without relying on WebKit or
the global hotkey; hiding preserves the draft. Native attachment sheets handle
Escape themselves. Closing Settings also ends its modal session.
Conversations are session-only and are not saved across app restarts. **New chat**
is destructive after confirmation. Attachment import and completed responses do
not move keyboard focus away from what you are editing.

### Attachments, Math, and Code

Click the chat input, then **⌘V** to attach a screenshot from the clipboard or
files copied in Finder. You can also drop files anywhere over the chat or click
**+** to choose several files. Ordinary pasted text stays in the input. Press
Enter to send, or Shift+Enter for a new line; files can be sent without a message.

| Files | Handling |
|---|---|
| PNG, JPEG, TIFF, HEIC and other single-frame ImageIO images | Converted to PNG, up to 2048 px on the longest side; requires a vision model |
| PDF | Sent as a document to OpenAI/OpenRouter/Anthropic; Ollama receives extracted text |
| Code, TXT, Markdown, JSON, CSV, logs, other UTF-8/UTF-16 text | Read locally and included as named text attachments |
| DOCX, DOC, RTF, ODT, XLSX, PPTX | Text extracted locally; spreadsheet values use the file's cached values |

Limits: **16 files / 64 MiB per import**, **32 MiB per file**, and **128 MiB / 256
attachments per chat session**, including converted content. PDFs allow up to
100 pages; extracted text is limited to 2 MiB. DOC/RTF input is limited to 2 MiB;
Office ZIP formats allow 16 MiB expanded content. Empty, encrypted, animated,
unreadable, or unsupported binary files produce an error. Office formatting,
embedded images/charts, video, audio, and archives are not interpreted. A provider
may impose lower limits; PDF/image support depends on the chosen model.

Math supports `\(...\)`, `\[...\]`, `$...$`, and `$$...$$`. Code fences preserve
indentation and display their language. **Copy code** copies the code alone;
the message copy button copies original Markdown/LaTeX. Code is displayed, not
executed. All rendering libraries and math fonts are bundled for offline use;
their versions/licenses are in `Sources/Ghostbar/Resources/WebAssets/README.md`.

### Wallpaper-Only Screenshots After a Rebuild

An ad-hoc rebuild changes the app's signing identity. macOS may still list an
enabled permission for the old build. In **Privacy & Security → Screen & System
Audio Recording**, remove the old Ghostbar entry with **−**, add the current
`/Applications/Ghostbar.app` with **+**, enable it, then quit and reopen Ghostbar.
The app checks permission before capture and shows a Settings shortcut when it
is missing, rather than accepting a wallpaper-only image as a successful capture.

## Data and Credentials

- Enter credentials in the app. This repository includes no personal provider
  configuration, keys, conversation data, model downloads, or app backups.
- API keys are entered in Settings and stored in macOS Keychain, never hardcoded
  in source or bundled configuration. Other settings remain in UserDefaults.
  An existing plaintext API key is migrated on first successful access and removed
  from UserDefaults only after the Keychain write succeeds. Keychain failures are
  shown instead of discarding a key or silently falling back to plaintext storage.
  Settings stays open on a failed save so you can retry. Do not commit preference
  exports, `.env` files or local handoff files.
- OpenCode mode uses OpenCode's own configuration and credential handling. It does
  not read credentials into Ghostbar's settings, copy them to Keychain, or bundle
  them in the app. Runtime passwords are generated per response and never logged.
- Prompts, relevant history, and attached file contents go to your chosen provider
  when you send. Importing/previewing a file does not upload it.
  With Web on, the latest question goes to DuckDuckGo, and the first three result
  websites receive normal page requests from your Mac. Search snippets and extracted
  page text then go to your chosen model. The search service never receives your
  model API key.
- Whisper audio transcription and document text extraction run locally. Chat uses
  system fonts and bundled math fonts; it makes no Google Fonts/CDN requests.
- System-wide dictation keeps audio on this Mac. Optional AI cleanup and
  voice-to-action send the transcript, selection, and optional screenshot to your
  chosen model, the same providers used by chat. OpenSuite reads
  `~/.config/opensuite/config.json` only when that file exists.

## Check the Changes

Run on macOS in a GUI session; no API key is needed for the regression check:

```bash
python3 scripts/prepare_scrapling.py
swift build -c release
bash Checks/run.sh
```

For visible-window/menu/sheet checks and permission-dependent tap lifecycle checks:

```bash
bash Checks/run.sh --window-motion --event-tap
```

The tap lifecycle check skips when Accessibility access is unavailable. It never
requests permission or posts keyboard events; physical cross-application shortcut
delivery still requires a manual check with the installed app.

Checks cover SSE framing, split Unicode, citation validation/deduplication,
terminal events, errors, existing parsers, Web controls, retry, Stop, and link
handling in WKWebView, rendered math/code, raw copy, attachment formats/limits,
provider payloads, clipboard/drop import bridges, and attachment history/retries.
They also cover elevated Pin state/restoration, real native hotkey registration
and conflicts, native/tap routing, repeat suppression, rebinding, suspension, and
cleanup without requesting permissions. Voice dictation checks cover OpenSuite
fallback/merge, local transcript cleanup, safe action routing, paste fallback,
the default shortcuts, the Hold-Fn debounce/cancel/release state machine,
Hands action parsing and coordinate mapping, Hands loop abort/step-cap safety,
Fn+Control push-to-talk, required permission readiness and Settings deep links,
the recording HUD and orb HUD state machines, Fn+Control Ultron flow, Nūs
highlight routing and JSON/coordinate mapping, OpenCode prompt parsing and
shell escaping, and Reset Settings preserving provider credentials.
Checks use fixture files and captured requests, with no provider calls. Physical
keyboard/Finder gestures and live provider acceptance are separate integration checks.
Search fixtures cover URL/query decoding, page extraction, result deduplication,
public URL filtering, failure handling, cancellation and provider-independent
request construction. Credential checks use fake preferences/Keychain stores,
including migration and storage failures; they never read your real keys.
The first build/check downloads hash-pinned dependencies into `.build`; subsequent
runs reuse them. Extraction checks execute the actual bundled Scrapling library.
Universal DMG packaging also tests extraction from the signed, mounted installer
without opening the app. Runtime provenance and licenses are documented in
`Sources/Ghostbar/Resources/Scrapling/README.md`.

An optional live retrieval check makes one real search and fetches its first three
pages, without a model call or API key (run the checks above to compile it first):

```bash
.build/checks/independent-search --live
```

To check your installed OpenCode's actual model discovery without making a paid
inference request:

```bash
.build/checks/opencode --live-discovery
```

OpenCode regression checks mock its process/API and cover model identity parsing,
transcript and attachment conversion, tool-denial checks, streaming and cancellation.

## UI Design References

The interface follows [Apple's Liquid Glass/AppKit guidance](https://developer.apple.com/videos/play/wwdc2025/310/)
for native material, concentric corners, and readable content, plus its
[accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility).
Desktop interaction references include [ChatGPT's companion window and keyboard controls](https://help.openai.com/en/articles/9703738-chatgpt-macos-app-release-notes)
and [Raycast AI Chat's code/attachment interactions](https://manual.raycast.com/ai/ai-chat).

## OpenSuite

Ghostbar Superbuffed is a modular OpenSuite app. It can share optional settings
with other OpenSuite tools through `~/.config/opensuite/config.json` and keeps
working when that file is missing. Companion app:
[OpenPad](https://github.com/3xecutablefile/Openpad). Repository metadata is in
`opensuite.json`.

## Upstream


Original project: [rbc33/Ghostbar](https://github.com/rbc33/Ghostbar).
This fork started at upstream commit `7d895c0`.
