import Foundation

enum RequiredPermission: String, CaseIterable, Equatable {
    case accessibility
    case microphone
    case screenRecording

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .microphone: return "Microphone"
        case .screenRecording: return "Screen & System Audio Recording"
        }
    }

    var detail: String {
        switch self {
        case .accessibility:
            return "Lets Ghostbar read the focused field, insert dictation, and run Hands."
        case .microphone:
            return "Lets Ghostbar hear Hold Fn + Control and other voice shortcuts."
        case .screenRecording:
            return "Lets Ghostbar capture the screen for Hands and highlight overlays."
        }
    }

    var settingsURL: String {
        switch self {
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        }
    }

    var actionTitle: String {
        switch self {
        case .accessibility: return "Enable Accessibility"
        case .microphone: return "Enable Microphone"
        case .screenRecording: return "Enable Screen Recording"
        }
    }
}

struct RequiredPermissionsStatus: Equatable {
    var accessibilityGranted: Bool
    var microphoneGranted: Bool
    var screenRecordingGranted: Bool

    var isReady: Bool {
        accessibilityGranted && microphoneGranted && screenRecordingGranted
    }

    var missing: [RequiredPermission] {
        RequiredPermission.allCases.filter { !isGranted($0) }
    }

    func isGranted(_ permission: RequiredPermission) -> Bool {
        switch permission {
        case .accessibility: return accessibilityGranted
        case .microphone: return microphoneGranted
        case .screenRecording: return screenRecordingGranted
        }
    }

    static func settingsURL(for permission: RequiredPermission) -> String {
        permission.settingsURL
    }
}
