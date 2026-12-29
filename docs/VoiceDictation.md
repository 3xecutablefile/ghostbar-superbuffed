# System-wide dictation and voice-to-action

Ghostbar Superbuffed can dictate into any macOS app and run cursor-context voice commands. Both modes stay off until you enable them in Settings. Existing chat microphone transcription and the optional OpenVoiceOS assistant are unchanged.

## Dictation

1. Install whisper.cpp and a GGML model, as described in the README.
2. Open **Settings → Voice**, enable **system-wide dictation**, and grant the required Accessibility, Microphone, and Screen & System Audio Recording permissions. Ghostbar shows a **Required Permissions** panel on launch, and again if Hold Fn + Control, Hands, or highlight starts while any of those three is missing.
3. Focus a text field in any app.
4. Press **Control+Option+Command+D** to start and press it again to stop, or switch the mode to **Push to talk** and hold the shortcut. You can also set the push-to-talk trigger to **Hold Fn + Control** or **Hold Fn** and choose **Dictation**.

Ghostbar records locally, transcribes with Whisper, strips filler words, and inserts the cleaned text through Accessibility. If the focused control rejects Accessibility insertion, Ghostbar pastes and restores the previous clipboard text. Optional **AI cleanup** sends only the transcript to your selected OpenCode or custom model.

## Voice-to-action

Enable **cursor-context voice-to-action**. Hold or press **Control+Option+Command+V**, or hold **Fn + Control** when that is the push-to-talk trigger, then speak. Ghostbar reads the frontmost app, selected text, cursor position, and optional screenshot, then:

- rewrites the selection in place
- drafts a reply without sending it
- answers in the stealth notch overlay
- highlights a named on-screen control ("Where's unmute?", "Where is the button to open the Grok Bot?")
- adds a spoken item to the notch task list
- copies the selection or opens chat
- refuses destructive or outbound send commands
- runs Hands mode GUI actions when that Settings toggle is on
- prompts OpenCode in a new Terminal window (`prompt OpenCode to …`, `ask OpenCode in <folder> to …`, or the spoken alias `prompt Claude …`)

OpenCode requests keep the existing deny-all tool rule. Screen capture runs only when Screen Recording is already allowed and **Include screen context** is on.

## Hold Fn + Control

**Settings → Voice** includes **Push to talk**. The default trigger is **Hold Fn + Control**, which avoids conflicting with a single Fn press opening the macOS input-source or emoji picker. You can still choose **Hold Fn**, **Shortcuts only**, or **Off**. The hold action is Voice-to-Action or Dictation.

Ghostbar waits about 150 ms after Fn + Control go down so a quick tap does not start recording. If any other non-modifier key is pressed during that debounce, the pending hold is cancelled. Single Fn is ignored while Fn + Control is the active trigger. Release either key to stop recording and run the configured action.

`⌃⌥⌘D` and `⌃⌥⌘V` keep working alongside the hold trigger. The mode is stored as `fnHoldMode` and `fnHoldTrigger` in `com.local.ghostbar` preferences and in `~/.config/opensuite/config.json` under `ghostbar`.

## Orb HUD and talk-back

Hold **Fn + Control** is the Ultron trigger. Ghostbar does not listen continuously in the background. Holding the keys pops up a click-through black capsule with a pulsing red glowing orb and live mic waveform. Releasing transcribes with Whisper, shows the transcript in the pill, then morphs the orb into two counter-rotating rings with live status such as **Finding on screen…**, **Opening Spotify…**, or **Prompting OpenCode…**. Speaking pulses synapse lines while Ghostbar talks. Done shows a short confirmation, then fades after about 2.5 seconds.

**Speak voice confirmations and answers** (`voiceTalkBackEnabled`, default on) uses `AVSpeechSynthesizer`. Starting a new Hold Fn + Control command or pressing Escape stops any current speech immediately.

Nūs visual queries such as **where is the button to open the grok bot**, **show me where settings is**, **point to the submit button**, **highlight the search bar**, and **how do I find …** take the highlight path. Ghostbar shows **Finding on screen…**, draws the cyan highlight, and speaks a short pointer such as **Right here — click Open Grok Bot**. If Screen Recording is missing, the Required Permissions checklist opens.

## OpenCode terminal prompts

Say **prompt OpenCode to fix the tests**, **ask OpenCode in test1 to fix the tests**, or **prompt Claude to make an ad in folder test1**. Ghostbar resolves the folder under `~/`, Desktop, Documents, Projects, Developer, or an exact path, opens Terminal in that folder, launches `opencode`, and sends the prompt. Folder and executable paths are shell-quoted; the spoken task is pasted rather than interpolated into the shell command.

## OpenSuite

Ghostbar reads optional shared settings from `~/.config/opensuite/config.json`. If the file is missing or invalid, Ghostbar keeps its own UserDefaults. Saving Voice settings writes a `ghostbar` section and shared `stealthMode` / `voiceCleanup` keys without removing unrelated OpenPad or ecosystem values.

See `opensuite.json` for ecosystem metadata. OpenPad: https://github.com/3xecutablefile/Openpad
