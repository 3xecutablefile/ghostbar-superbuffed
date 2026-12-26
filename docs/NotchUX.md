# Notch hover line, pointer, tasks, and Hands mode

Ghostbar Superbuffed adds lightweight notch UX inspired by glanceable MacBook overlays. Chat, dictation, OpenVoiceOS, Sparkle updates, and screen-share hiding stay in place. New overlay windows use `sharingType = .none` while stealth mode is on, matching the chat panel.

## Notch hover line

A thin white line sits on the bottom edge of the notch. When idle it retracts to a short segment. Moving the mouse toward the notch expands the line and reveals the Ghostbar trigger:

- Click the line to show or hide chat.
- Click the chevron under the expanded line to open the task list.

Turn the line off in **Settings → Notch**. The overlay follows Reduce Motion.

## Where's X?

With voice-to-action enabled, ask a spatial question such as **Where's unmute?** or **Point to the export button**. Ghostbar searches the Accessibility tree of the frontmost app, then falls back to a screenshot and the selected vision-capable model. It draws a white pointer on the desktop at the mapped coordinates.

The pointer dismisses on click, Escape, or after a few seconds. Mapping converts Accessibility top-left coordinates and normalized screenshot coordinates onto AppKit screen points, including secondary displays.

## Notch task list

Open **Task List** from the menu-bar hexagon, the hover-line chevron, or by saying **what's on my list**. Add items in the dropdown or say **Add "finish the video" to my list**. Tasks are stored in `~/.config/opensuite/ghostbar-tasks.json` and mirrored to Application Support.

## Hands mode

**Hands mode** is off by default. When you enable it in Settings, voice-to-action may open **TextEdit** or **Notes** and type a drafted checklist after a confirmation sheet. Other apps, outbound send commands, and shell commands remain blocked. Accessibility permission is required to type into the opened app.

## Settings and OpenSuite

Notch toggles live in **Settings → Notch** and in the `ghostbar` section of `~/.config/opensuite/config.json`:

- `notchHoverLineEnabled` (default true)
- `taskListEnabled` (default true)
- `handsModeEnabled` (default false)
