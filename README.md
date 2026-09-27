# Ghostbar Web Search

A modified version of [rbc33/Ghostbar](https://github.com/rbc33/Ghostbar), with
optional OpenAI/Azure web search, streaming answers, and clickable sources.
The original Swift/AppKit app and its Git history are retained.

## What This Fork Adds

- **Web: on/off** beside the message box. Off uses the existing chat API;
  on uses the Responses API with the hosted `web_search` tool.
- A **Sources** list beneath searched answers, with links that open in your
  default browser. Markdown links in answers are clickable too.
- Streaming that preserves UTF-8 across network chunks, handles provider errors,
  and finishes on terminal Responses events.
- Cancellation and retry handling that keeps the original search mode.
- A runnable regression check using the actual WKWebView.

Web search requires a model and endpoint supporting the Responses API's
`web_search` tool. An OpenAI-compatible Chat Completions endpoint alone is not
enough. Requests use your configured API key, and provider usage charges apply.

## Build and Run

Requirements: macOS 13 or later and Xcode Command Line Tools with Swift 5.9+.
Builds use your Mac's native architecture.

```bash
git clone https://github.com/3xecutablefile/ghostbar-web-search.git
cd ghostbar-web-search
bash build.sh
open Ghostbar.app
```

The script produces `Ghostbar.app` and a DMG. To install, quit any running
Ghostbar instance and copy the app into Applications. The build is ad-hoc signed,
not notarized; macOS may require **Privacy & Security → Open Anyway** on first launch.

The menu-bar hexagon opens chat and Settings. This fork retains Ghostbar's
`com.local.ghostbar` bundle ID and therefore shares existing Ghostbar preferences.
The upstream Homebrew cask and upstream releases do not contain this fork's changes.

## Configure Your Provider

Open **menu-bar hexagon → Settings**, or the gear in the chat header.

| Field | OpenAI | Azure OpenAI |
|---|---|---|
| Backend | `OpenAI` | `OpenAI` |
| URL | `https://api.openai.com/v1` | `https://YOUR-RESOURCE.openai.azure.com/openai/v1` |
| API key | Your own key | Your own resource key |
| Model | A model supporting web search | Your deployment supporting web search |

Enter the base URL without `/responses` or `/chat/completions`. Click **Test**,
refresh the model list, select a model, and **Save**. Test checks model discovery;
send a message to verify inference. The model picker requires the exact model or
deployment ID to appear in the endpoint's `/models` response.

Click **Web: off** to enable search, then send your question. Search starts off
when the chat page loads. Providers without the required API return an error;
Ghostbar does not silently substitute an ordinary answer.

### How Search Works

With Web enabled, Ghostbar calls `POST <base URL>/responses` using:

```json
{
  "model": "YOUR-MODEL-OR-DEPLOYMENT",
  "input": "Your question and conversation context",
  "tools": [{"type": "web_search"}],
  "tool_choice": "required",
  "stream": true,
  "store": false
}
```

The provider executes search and supplies citation annotations. Ghostbar streams
the text and displays those citations. Retrieval and freshness depend on the
provider; this feature does not automate a local browser.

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
Allow Microphone permission for voice and Screen Recording permission for capture.
Transcription fills the input box; press Enter to send it.

| Action | Default Shortcut |
|---|---|
| Show/hide chat | Command+Option+M |
| Start/stop microphone, with chat focused | Press and release Command+Option |
| Capture screenshot, with chat focused | Press and release Command+Shift |
| Send / new line | Enter / Shift+Enter |

Shortcut bindings are editable in Settings. Screenshots require a vision-capable
model. Screen-capture exclusion is inherited from upstream and depends on macOS
and the capture application; universal invisibility is not verified here.

## Data and Credentials

- Enter credentials in the app. This repository includes no personal provider
  configuration, keys, conversation data, model downloads, or app backups.
- The existing app stores its settings and API key in macOS UserDefaults, not
  Keychain. Do not commit preference exports or local handoff files.
- Prompts, relevant history, and attached screenshots go to your chosen provider.
  Web-search queries are processed by that provider's search infrastructure.
- Whisper audio transcription runs locally. The inherited chat stylesheet also
  requests JetBrains Mono from Google Fonts, including with a local AI backend.

## Check the Changes

Run on macOS in a GUI session; no API key is needed for the regression check:

```bash
swift build -c release
swiftc \
  Sources/Ghostbar/Streaming/StreamParsers.swift \
  Sources/Ghostbar/Streaming/StreamDelegate.swift \
  Sources/Ghostbar/Resources/ChatHTML.swift \
  Checks/WebSearchCheck.swift \
  -o .build/web-search-check
.build/web-search-check
```

Checks cover SSE framing, split Unicode, citation validation/deduplication,
terminal events, errors, existing parsers, Web controls, retry, Stop, and link
handling in WKWebView. Live API capability was also verified on Azure; the
in-app end-to-end test is separate from these automated checks.

## Upstream

Original project: [rbc33/Ghostbar](https://github.com/rbc33/Ghostbar).
This fork started at upstream commit `7d895c0`. The inherited `index.html` is an
archived upstream landing page; the setup instructions for this fork are above.
