# GhostBar voice on macOS 13+

Voice defaults to off. Enabling it permits each accepted question to trigger screen sharing with the configured model, web search and audible playback through the host app. Grant Screen Recording to GhostBar and microphone access to the OVOS listener. Check the privacy settings of the chosen speech recognition provider.

## Local listener

Select a vision-capable model in chat. In the GhostBar menu bar, open **Voice Assistant…**, enable voice, enter the installed phrase and save. Voice uses a new screenshot per question, separate from typed chat. DuckDuckGo receives up to 500 characters of the question. Screen capture runs alongside search. Voice uses result snippets to avoid waiting for article downloads. If capture or retrieval fails the notch shows the error. No screenshot is added to chat history. The configured provider may retain requests.

1. Run an OpenVoiceOS message bus and listener with a working wake model and speech-to-text plugin. Use a dedicated listener-only setup. Leave OVOS skills, intent responders and speech output off to avoid a second answer. GhostBar never publishes messages to the bus.
2. Merge this section into the active OVOS `mycroft.conf` and restart the bus and listener. If using containers, publish the port to host loopback only. Never expose the bus to the LAN.

```json
{"websocket":{"host":"127.0.0.1","port":8181,"route":"/core","ssl":false}}
```

3. Enter the phrase that the installed wake model actually emits, for example `hey mycroft` for `hey_mycroft`. Changing the field only filters events. Custom words require a corresponding OVOS model. Check that the listener emits `recognizer_loop:wakeword` with `data.utterance` or `data.wakeword`, followed within 15 seconds by `recognizer_loop:utterance` with `data.utterances` (first alternative used). Without both events nothing is submitted.
4. Use only on a trusted single-user machine. The local bus has no client authentication. Other local processes can forge wake and question events and trigger screenshot sharing. Disable voice on shared machines. The service neither persists nor logs messages.

## Integration

Keep one `@MainActor` `OVOSVoiceService()` alive. Set closures before calling `start(wakePhrase:)` after opt-in. `true` means configuration accepted; connection failures invoke `onUnavailable` and retry with 1 to 30 seconds of backoff.

- `onWake: () -> Void`: show listening state. Repeated wakes within one second are ignored. A fresh wake cancels the previous turn.
- `onQuestion: (UUID, String) -> Void`: retain the ID and start one chat request with fresh capture and search in parallel. Send only the question to search. Ignore updates for superseded IDs in the UI as well.
- `speak(_ answer: String, for id: UUID, final: Bool = false)`: pass cumulative append-only plain text, excluding citations and markup if desired. Call once more with `final: true` to flush the tail. Punctuation and newlines trigger speech, so abbreviations or decimals split across chunks can cause early pauses.
- `onCancel: () -> Void`: clear the tracked ID, cancel pending capture, search and generation, and hide the notch. Call `cancel()` on dismissal or request failure. Call `stop()` on disable or termination. Cancellation cannot recall already transmitted context.

## Checks

From the repository root on macOS, run:

```sh
mkdir -p .build/checks
swiftc -target "$(uname -m)-apple-macosx13.0" Sources/Ghostbar/Services/OVOSVoiceService.swift Checks/OVOSVoiceCheck.swift -o .build/checks/ovos-voice
.build/checks/ovos-voice
```

Then test with a trusted local listener and a non-sensitive screen: verify wrong phrases do nothing, one wake yields one answer, speech starts before a multi-sentence stream ends, dismissal stops audio, and disabling voice prevents further requests. Restart the bus and check reconnection. Measure wake-to-notch and first-sentence-to-audio latency on the target Mac.
