#!/bin/bash
# Bash / macOS; run from the repository root. Offline checks after dependency preparation; no provider credentials.
set -euo pipefail
mkdir -p .build/checks
python3 scripts/prepare_scrapling.py
python3 Checks/ScraplingCheck.py
python3 -B Checks/ReleaseVersionCheck.py
target="$(uname -m)-apple-macosx13.0"
swiftc -target "$target" Sources/Ghostbar/Services/OVOSVoiceService.swift Checks/OVOSVoiceCheck.swift -o .build/checks/ovos-voice
.build/checks/ovos-voice
swiftc -target "$target" Sources/Ghostbar/Config/OpenSuiteConfig.swift \
  Sources/Ghostbar/Services/WakeWordMatcher.swift Sources/Ghostbar/Services/OpenCodePromptIntent.swift \
  Sources/Ghostbar/Services/DictationCleanup.swift Sources/Ghostbar/Services/VoiceActionRouter.swift \
  Sources/Ghostbar/Services/SpatialQuery.swift Sources/Ghostbar/Services/TaskListStore.swift \
  Sources/Ghostbar/Services/HandsAllowlist.swift \
  Sources/Ghostbar/Config/RecordingShortcut.swift Sources/Ghostbar/Config/FnHoldMachine.swift \
  Sources/Ghostbar/Config/FnControlHoldMachine.swift \
  Checks/VoiceDictationCheck.swift -o .build/checks/voice-dictation
.build/checks/voice-dictation
swiftc -target "$target" Sources/Ghostbar/Config/OpenSuiteConfig.swift \
  Sources/Ghostbar/Services/WakeWordMatcher.swift \
  Sources/Ghostbar/Config/FnHoldMachine.swift Sources/Ghostbar/Config/FnControlHoldMachine.swift \
  Sources/Ghostbar/Services/HandsAllowlist.swift Sources/Ghostbar/Services/PointerCoordinateMapper.swift \
  Sources/Ghostbar/Services/TaskListStore.swift Sources/Ghostbar/Services/SpatialQuery.swift \
  Sources/Ghostbar/Services/NotchHoverLayout.swift Checks/NotchUXCheck.swift -o .build/checks/notch-ux
.build/checks/notch-ux
swiftc -target "$target" Sources/Ghostbar/Config/RequiredPermissionsStatus.swift \
  Sources/Ghostbar/Config/RecordingHUDMachine.swift Checks/PermissionsHUDCheck.swift \
  -o .build/checks/permissions-hud
.build/checks/permissions-hud
swiftc -target "$target" Sources/Ghostbar/Config/OpenSuiteConfig.swift \
  Sources/Ghostbar/Config/FnHoldMachine.swift Sources/Ghostbar/Config/FnControlHoldMachine.swift \
  Sources/Ghostbar/Services/WakeWordMatcher.swift Sources/Ghostbar/Config/OrbHUDMachine.swift \
  Sources/Ghostbar/Services/OpenCodePromptIntent.swift Sources/Ghostbar/Services/VoiceActionRouter.swift \
  Sources/Ghostbar/Services/SpatialQuery.swift Sources/Ghostbar/Services/TaskListStore.swift \
  Sources/Ghostbar/Services/HandsAllowlist.swift \
  Checks/OrbHUDCheck.swift -o .build/checks/orb-hud
.build/checks/orb-hud
swiftc -target "$target" Sources/Ghostbar/Services/DictationCleanup.swift \
  Sources/Ghostbar/Services/OpenCodePromptIntent.swift \
  Sources/Ghostbar/Services/VoiceActionRouter.swift Sources/Ghostbar/Services/SpatialQuery.swift \
  Sources/Ghostbar/Services/TaskListStore.swift Sources/Ghostbar/Services/HandsAllowlist.swift \
  Sources/Ghostbar/Services/PointerCoordinateMapper.swift Sources/Ghostbar/Services/HighlightAction.swift \
  Checks/HighlightCheck.swift -o .build/checks/highlight
.build/checks/highlight
swiftc -target "$target" Sources/Ghostbar/Config/OpenSuiteConfig.swift \
  Sources/Ghostbar/Services/WakeWordMatcher.swift Sources/Ghostbar/Services/OpenCodePromptIntent.swift \
  Sources/Ghostbar/Config/FnHoldMachine.swift Sources/Ghostbar/Config/FnControlHoldMachine.swift \
  Sources/Ghostbar/Config/SettingsReset.swift \
  Sources/Ghostbar/Services/HandsAllowlist.swift Sources/Ghostbar/Services/HandsAction.swift \
  Sources/Ghostbar/Services/HandsLoop.swift Sources/Ghostbar/Services/PointerCoordinateMapper.swift \
  Sources/Ghostbar/Services/VoiceActionRouter.swift Sources/Ghostbar/Services/SpatialQuery.swift \
  Sources/Ghostbar/Services/TaskListStore.swift \
  Checks/HandsControlCheck.swift -o .build/checks/hands-control
.build/checks/hands-control
swiftc -parse-as-library -target "$target" Checks/UpdateArtifactCheck.swift -o .build/checks/update-artifact
.build/checks/update-artifact
swiftc -target "$target" Sources/Ghostbar/Services/AppUpdater.swift Checks/AppUpdaterCheck.swift -o .build/checks/app-updater
.build/checks/app-updater
swiftc -target "$target" Sources/Ghostbar/Services/WebSearch.swift Sources/Ghostbar/Services/ScraplingBridge.swift Checks/IndependentSearchCheck.swift -o .build/checks/independent-search
.build/checks/independent-search
swiftc -target "$target" Sources/Ghostbar/Config/BackendConfig.swift Sources/Ghostbar/Config/OpenCodeConfiguration.swift Checks/BackendCredentialCheck.swift -o .build/checks/backend-credentials
.build/checks/backend-credentials
swiftc -target "$target" Sources/Ghostbar/Config/BackendConfig.swift Sources/Ghostbar/Config/OpenCodeConfiguration.swift \
  Sources/Ghostbar/WebView/ChatAttachment.swift Sources/Ghostbar/Services/OpenCodeService.swift \
  Checks/OpenCodeCheck.swift -o .build/checks/opencode
.build/checks/opencode
swiftc -target "$target" Sources/Ghostbar/Config/RecordingShortcut.swift \
  Sources/Ghostbar/App/NativeGlobalHotKey.swift Sources/Ghostbar/App/GlobalHotKey.swift \
  Checks/GlobalHotKeyCheck.swift -o .build/checks/global-hotkey
.build/checks/global-hotkey "$@"
swiftc -target "$target" Sources/Ghostbar/Streaming/StreamParsers.swift \
  Sources/Ghostbar/Streaming/StreamDelegate.swift Sources/Ghostbar/Resources/RichContent.swift \
  Sources/Ghostbar/Resources/ChatHTML.swift Sources/Ghostbar/UI/PrivateDropdown.swift \
  Checks/WebSearchCheck.swift -o .build/checks/web-content
.build/checks/web-content
swiftc -target "$target" Sources/Ghostbar/WebView/ChatAttachment.swift Checks/AttachmentCheck.swift -o .build/checks/attachments
.build/checks/attachments
# Each subdirectory contains library code; the app's main.swift is at the root.
swiftc -target "$target" Sources/Ghostbar/*/*.swift Checks/BackendFixture.swift Checks/AttachmentBridgeCheck.swift -o .build/checks/attachment-bridge
.build/checks/attachment-bridge
swiftc -target "$target" Sources/Ghostbar/*/*.swift Checks/BackendFixture.swift Checks/WindowUICheck.swift -o .build/checks/window-ui
.build/checks/window-ui "$@"
