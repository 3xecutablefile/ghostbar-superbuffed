# System-wide dictation and voice-to-action

Ghostbar Superbuffed can dictate into any macOS app and run cursor-context voice commands. Both modes stay off until you enable them in Settings. Existing chat microphone transcription and the optional OpenVoiceOS assistant are unchanged.

## Dictation

1. Install whisper.cpp and a GGML model, as described in the README.
2. Open **Settings → Voice**, enable **system-wide dictation**, and allow Microphone and Accessibility.
3. Focus a text field in any app.
4. Press **Control+Option+Command+D** to start and press it again to stop, or switch the mode to **Push to talk** and hold the shortcut.

Ghostbar records locally, transcribes with Whisper, strips filler words, and inserts the cleaned text through Accessibility. If the focused control rejects Accessibility insertion, Ghostbar pastes and restores the previous clipboard text. Optional **AI cleanup** sends only the transcript to your selected OpenCode or custom model.

## Voice-to-action

Enable **cursor-context voice-to-action**. Hold or press **Control+Option+Command+V**, then speak. Ghostbar reads the frontmost app, selected text, cursor position, and optional screenshot, then:

- rewrites the selection in place
- drafts a reply without sending it
- answers in the stealth notch overlay
- points at a named on-screen control ("Where's unmute?")
- adds a spoken item to the notch task list
- copies the selection or opens chat
- refuses destructive or outbound send commands
- runs Hands mode actions only when that Settings toggle is on and you confirm

OpenCode requests keep the existing deny-all tool rule. Screen capture runs only when Screen Recording is already allowed and **Include screen context** is on.

## OpenSuite

Ghostbar reads optional shared settings from `~/.config/opensuite/config.json`. If the file is missing or invalid, Ghostbar keeps its own UserDefaults. Saving Voice settings writes a `ghostbar` section and shared `stealthMode` / `voiceCleanup` keys without removing unrelated OpenPad or ecosystem values.

See `opensuite.json` for ecosystem metadata. OpenPad: https://github.com/3xecutablefile/Openpad
