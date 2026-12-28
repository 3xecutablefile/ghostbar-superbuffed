import Foundation

@main
struct PermissionsHUDCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func main() {
        checkPermissionsStatus()
        checkRecordingHUDMachine()
        print("Permissions and recording HUD checks passed")
    }

    static func checkPermissionsStatus() {
        let ready = RequiredPermissionsStatus(
            accessibilityGranted: true,
            microphoneGranted: true,
            screenRecordingGranted: true
        )
        require(ready.isReady, "All three granted permissions make Ghostbar ready")
        require(ready.missing.isEmpty, "A ready status has an empty missing list")

        let missingMic = RequiredPermissionsStatus(
            accessibilityGranted: true,
            microphoneGranted: false,
            screenRecordingGranted: true
        )
        require(!missingMic.isReady, "Any missing required permission keeps Ghostbar from being ready")
        require(missingMic.missing == [.microphone], "Missing microphone is reported by name")

        let missingAX = RequiredPermissionsStatus(
            accessibilityGranted: false,
            microphoneGranted: true,
            screenRecordingGranted: true
        )
        require(!missingAX.isReady && missingAX.missing == [.accessibility],
                "Missing Accessibility is reported by name")

        let missingScreen = RequiredPermissionsStatus(
            accessibilityGranted: true,
            microphoneGranted: true,
            screenRecordingGranted: false
        )
        require(!missingScreen.isReady && missingScreen.missing == [.screenRecording],
                "Missing Screen Recording is reported by name")

        let missingAll = RequiredPermissionsStatus(
            accessibilityGranted: false,
            microphoneGranted: false,
            screenRecordingGranted: false
        )
        require(missingAll.missing == [.accessibility, .microphone, .screenRecording],
                "The missing list keeps Accessibility, Microphone, then Screen Recording order")

        require(RequiredPermissionsStatus.settingsURL(for: .accessibility)
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                "Accessibility opens the Privacy Accessibility pane")
        require(RequiredPermissionsStatus.settingsURL(for: .microphone)
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
                "Microphone opens the Privacy Microphone pane")
        require(RequiredPermissionsStatus.settingsURL(for: .screenRecording)
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                "Screen Recording opens the Privacy Screen Capture pane")
        require(RequiredPermission.accessibility.settingsURL == RequiredPermissionsStatus.settingsURL(for: .accessibility),
                "Permission rows expose the same Settings deep links")
        require(RequiredPermission.screenRecording.title == "Screen & System Audio Recording",
                "Screen Recording uses the current macOS privacy title")
    }

    static func checkRecordingHUDMachine() {
        var hud = RecordingHUDMachine()
        require(hud.phase == .idle, "Recording HUD starts idle")

        hud.startListening()
        require(hud.phase == .listening(level: 0), "Hold-to-talk immediately enters listening")
        require(hud.phase.label == "Listening…", "Listening uses the live recording label")

        hud.updateLevel(0.42)
        require(hud.phase == .listening(level: 0.42), "Listening stores the live microphone level")
        hud.updateLevel(1.8)
        require(hud.phase == .listening(level: 1), "Microphone levels clamp to 1")
        hud.updateLevel(-0.2)
        require(hud.phase == .listening(level: 0), "Microphone levels clamp to 0")

        hud.beginTranscribing()
        require(hud.phase == .transcribing, "Key release moves listening into transcribing")
        require(hud.phase.label == "Transcribing…", "Transcribing uses the processing label")
        hud.updateLevel(0.9)
        require(hud.phase == .transcribing, "Levels after release do not return the HUD to listening")

        hud.beginWorking()
        require(hud.phase == .working, "Transcription completion moves the HUD into working")
        require(hud.phase.label == "Working…", "Working uses the action label")

        hud.finish()
        require(hud.phase == .idle, "The HUD returns to idle after the turn finishes")
        require(!hud.phase.isVisible, "Idle hides the recording pill")

        hud.beginTranscribing()
        require(hud.phase == .idle, "Transcribing cannot start from idle")
        hud.startListening(level: 0.2)
        hud.beginWorking()
        require(hud.phase == .working, "Working can follow listening when a turn skips a visible transcribe frame")
        hud.finish()
        require(hud.phase == .idle, "A second turn also returns to idle")
    }
}
