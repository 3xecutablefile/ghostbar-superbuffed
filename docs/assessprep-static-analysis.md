# AssessPrep 12.2.0 — static inspection

## Result

The installed binary starts Apple's `AEAssessmentSession` and also uses ordinary
AppKit application hiding. Ghostbar's Pin now addresses the latter with
`NSWindow.canHide = false`. **An AssessPrep/AAC bypass has not been established.**
Window height, capture exclusion, and successful hotkey registration do not prove
that Ghostbar remains usable inside an assessment session.

AssessPrep and its helpers were never executed during this inspection. Only
file-reading tools, disassembly tools, and a separate AppKit window fixture ran.
The installed AssessPrep bundle was not modified.

## Artifact identity

- Path: `/Applications/AssessPrep.app/Contents/MacOS/AssessPrep`
- Bundle ID: `com.codeyug.assessprep-osx`
- Version: `12.2.0`, build `1`
- Universal Mach-O: arm64 and x86_64; analysis below covers arm64 only.
- Original executable SHA-256:
  `93c16018de26830ef1110194c2937701115ba245736090d49262929628eebb16`
- Extracted arm64 SHA-256:
  `0d34f26cfdf523aeb6ed98946aee5b29347803c9fd6e3ddf08ee06a41d13ecd6`

All addresses below are unslid virtual addresses in that arm64 slice, whose
`__TEXT` base is `0x100000000`. They are observations of code, not runtime traces.

## Findings

### Assessment sessions

The signed entitlements include
`com.apple.developer.automatic-assessment-configuration` and the assessment-agent
Mach lookup exception. The code imports `AEAssessmentSession`,
`AEAssessmentConfiguration`, `AEAssessmentApplication`, and
`AEAssessmentParticipantConfiguration`.

- `KioskMode.setAACMode(security:)`, `0x10006d228`, selects start/end paths.
- `AEAssessmentSessionManager.startAssessmentSession()` has an asynchronous
  closure at `0x10008f1d8`. It calls `createParticipantConfiguration` at
  `0x10008f2cc`, constructs a session at `0x10008f2f8`, sets its delegate, and
  sends `begin` at `0x10008f42c`.
- `RootViewController.handleSecurity`'s timer closure, `0x10003df88`, checks
  session state. Its alternate path calls `changeSecurityWithAAC` at
  `0x10003e588`. Merely drawing above the main window does not replace this
  session lifecycle.

`createParticipantConfiguration`, `0x1000908c4`, disables spell checking and
predictive keyboard on macOS 15+, then calls `addNetworkDiagnosticsAccess`.
That function, `0x100090ac0`, creates a participant configuration, enables its
network access, and adds `com.apple.UserNotificationCenter` via
`setConfiguration:forApplication:` at `0x100090c7c`. This inspected configuration
path does not add Ghostbar.

Apple documents signature validation as enabled by default for participant
apps, requiring Apple distribution, notarization, or App Store distribution.
No signature-validation override appears in the inspected participant-construction
path. Changing Ghostbar's bundle identifier alone is therefore not an established
solution.

### Application hiding

`NativeSecurityManager.getFocus`, `0x1000e1f84`, checks `kioskModeRequested`,
activates its current application using options, and, on successful activation,
sends `hideOtherApplications` at `0x1000e20c8`.

This is different from loss of application focus and window stacking. Before this
change, Ghostbar set `hidesOnDeactivate = false` and a high window level but left
`canHide` at its default `true`. A separate AppKit probe confirmed that hiding
its own application removed such a panel from both AppKit visibility and the
Window Server's on-screen list. With `canHide = false`, the panel remained
on-screen and explicit `orderOut` still hid it.

Ghostbar now applies `canHide = !pinned` at creation and whenever it reapplies Pin.
The visible-window check exercises actual application hiding with an unpinned
control, pinned visibility, and explicit dismissal/reopening. This verifies
ordinary AppKit behavior, not behavior inside an AAC session.

### Focus-loss reporting

`NSWorkspaceHelper.appDeactivated`, `0x1000cfb68`, includes paths that mark
`isAppSwitched`, clear the clipboard, and post `executeSetFocusLost`.
`RootViewController.executeSetFocusLostNotification`, `0x100030834`, evaluates
`javascript:executeSetFocusLost('true')` (literal at `0x100030934`, invocation at
`0x1000309c0`). The native side therefore contains focus-loss reporting in
addition to visual restrictions. No claim about server handling follows from
this observation.

## Method and limitations

Metadata came from `plutil` and read-only `codesign` display. `lipo -thin arm64`
created a separate analysis copy. `nm`, `swift-demangle`, `strings`, and
`otool -tvV` provided symbols, literals, and disassembly. Objective-C selector
references were decoded from this slice's offset-form chained pointers and
matched to nearby `adrp`/`ldr` instructions. Conclusions above use the focused
instruction sites, not unrestricted register-propagation guesses.

REA admitted the thinned image, but both the procedure search and focused
function analysis timed out. No successful REA function dossier or evidence ID
was returned; the session was closed. The findings above use the local tool
outputs instead. Local scratch artifacts are under `.build/assessprep-static/`
and are excluded from Git.

Unresolved: actual Ghostbar hotkey delivery, text input, visibility, screenshots,
and provider networking during an AAC session; other architectures/versions;
remote web application behavior. No assessment session, assessment-agent probe,
target launch, or target helper invocation was used to resolve these unknowns.

## Verification

- `swift build -c release` passed.
- `bash Checks/run.sh` passed the full regression suite before packaging 1.3.4;
  the optional permission-dependent event-tap integration was not enabled.
- `WindowUICheck` compiled for macOS 13 arm64 with warnings treated as errors.
- `.build/checks/window-ui --window-motion` passed, including actual application
  hiding, pinned close/reopen/toggle, nonactivation, modal Settings, menus, and sheets.
- `git diff --check` passed for the code changes.
- The installed AssessPrep executable's SHA-256 still matched the original
  after inspection and checks.

## References

- [NSWindow.canHide](https://developer.apple.com/documentation/appkit/nswindow/canhide)
- [AEAssessmentSession](https://developer.apple.com/documentation/automaticassessmentconfiguration/aeassessmentsession)
- [AEAssessmentApplication](https://developer.apple.com/documentation/automaticassessmentconfiguration/aeassessmentapplication)
