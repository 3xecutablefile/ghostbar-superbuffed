import AppKit
import ApplicationServices
import AVFoundation

@MainActor
enum RequiredPermissions {
    static func snapshot() -> RequiredPermissionsStatus {
        RequiredPermissionsStatus(
            accessibilityGranted: AXIsProcessTrusted(),
            microphoneGranted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            screenRecordingGranted: CGPreflightScreenCaptureAccess()
        )
    }

    static func request(_ permission: RequiredPermission) {
        switch permission {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            )
            openSettings(for: .accessibility)
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async {
                        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
                            openSettings(for: .microphone)
                        }
                    }
                }
            case .authorized:
                break
            default:
                openSettings(for: .microphone)
            }
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
            openSettings(for: .screenRecording)
        }
    }

    static func openSettings(for permission: RequiredPermission) {
        guard let url = URL(string: permission.settingsURL) else { return }
        NSWorkspace.shared.open(url)
    }
}

@MainActor
final class PermissionsGate {
    static let shared = PermissionsGate()

    private let panel = PermissionsSetupPanel()
    var onStatusChange: (() -> Void)?

    func snapshot() -> RequiredPermissionsStatus {
        RequiredPermissions.snapshot()
    }

    @discardableResult
    func ensureReady() -> Bool {
        let status = snapshot()
        if !status.isReady {
            show()
        }
        return status.isReady
    }

    func showIfNeededOnLaunch() {
        if !snapshot().isReady {
            show()
        }
    }

    func show() {
        panel.onStatusChange = { [weak self] in
            self?.onStatusChange?()
        }
        panel.show()
    }

    func hide() {
        panel.hide()
    }
}
