# Notch hover line, pointer, tasks, and Hands mode

Ghostbar Superbuffed adds lightweight notch UX inspired by glanceable MacBook overlays. Chat, dictation, OpenVoiceOS, Sparkle updates, and screen-share hiding stay in place. New overlay windows use `sharingType = .none` while stealth mode is on, matching the chat panel.

## Notch hover line

A thin white line sits on the bottom edge of the notch. When idle it retracts to a short segment. Moving the mouse toward the notch expands the line and reveals the Ghostbar trigger:

- Click the line to show or hide chat.
- Click the chevron under the expanded line to open the task list.

Turn the line off in **Settings → Notch**. The overlay follows Reduce Motion.

## Where's X?

With voice-to-action enabled, ask a spatial question such as **Where's unmute?**, **Where is the button to open the Grok Bot?**, **Show me where settings is**, **Point to the submit button**, **Highlight the search bar**, or **How do I find …**. The same questions typed in chat also take this path. Ghostbar captures the Accessibility tree with element frames and a screenshot, then asks the selected model for a structured `highlight` action. It prefers the exact Accessibility frame when the model returns an element index, and otherwise maps screen or screenshot coordinates onto AppKit points. Point-only `x, y` values expand to a 72×40 box around that center.

Ghostbar draws a cyan highlight box around the control, a pulsing ring, and a labeled arrow. The overlay is click-through, dismisses on Escape, and fades out after about 7 seconds. Mapping converts Accessibility top-left coordinates and screenshot pixels onto AppKit screen points, including Retina and secondary displays.

## Notch task list

Open **Task List** from the menu-bar hexagon, the hover-line chevron, or by saying **what's on my list**. Add items in the dropdown or say **Add "finish the video" to my list**. Tasks are stored in `~/.config/opensuite/ghostbar-tasks.json` and mirrored to Application Support.

## Hands mode

**Hands mode** is on by default. When voice-to-action is enabled, spoken GUI commands start a multi-step Mac control loop:

1. Capture a ScreenCaptureKit screenshot and a compact Accessibility tree of the frontmost app.
2. Send the goal, step history, tree, and screenshot to the selected model.
3. Parse one JSON action: `open_app`, `open_url`, `click`, `double_click`, `right_click`, `drag`, `type_text`, `hotkey` / `press_key`, `scroll`, `wait`, or `done`.
4. Execute the action, then observe again, up to 15 steps.

Spoken Hands commands include ordinary GUI verbs such as play, move, drag, close, save, and refresh, while informational questions stay in text answers and where-is / show-me questions stay on the highlight path. Hands and visual highlight both require Screen Recording; if it is off, Ghostbar requests access and asks you to enable it in System Settings → Privacy & Security.

Normalized click coordinates use a top-left origin and are mapped onto Quartz / CGEvent points, including Retina scale and secondary displays. Accessibility element rects can be used instead of normalized points. `drag` accepts `fromX`/`fromY`/`toX`/`toY`, and also `x`/`y` as the grab point. The cursor glides to each target, a click-through AI pointer tracks the motion, clicks flash a ripple, and drags draw a short trail. Each click also flashes a short click-through target ring at the mapped coordinates so the click location is visible.

A stealth status pill near the notch shows the current step, for example `Clicking Search… (step 2/15)`, with a **Stop** button. Escape or a manual mouse move aborts immediately. **Settings → Notch → Confirm before risky actions** asks before deletes, sends, and submits. Ordinary clicks, app launches, navigation, and typing run without a prompt on every step. Shell commands stay blocked. Accessibility, Microphone, and Screen & System Audio Recording permissions are required.

Hold **Fn + Control** shows a click-through black orb pill just below the notch. Listening uses a pulsing red orb, live waveform, and transcript preview. Working morphs the orb into two counter-rotating rings with live Hands, Nūs, or OpenCode status such as **Finding on screen…**. Speaking pulses synapse lines while talk-back plays, then a short confirmation fades out. The Hands step pill with **Stop** remains available while Hands is running.

## Settings and OpenSuite

Notch toggles live in **Settings → Notch** and in the `ghostbar` section of `~/.config/opensuite/config.json`:

- `notchHoverLineEnabled` (default true)
- `taskListEnabled` (default true)
- `handsModeEnabled` (default true)
- `handsConfirmRisky` (default true)

**Reset Settings to Defaults** restores these values, Hold Fn + Control push-to-talk, and view defaults without wiping Keychain API keys or OpenCode provider selections.
